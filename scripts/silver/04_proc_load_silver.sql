/* =============================================================================
   04_proc_load_silver.sql
   silver.load_silver: bronze -> silver cleansing and conforming.

   Every rule below was written after profiling the bronze data
   (see tests/profile_bronze.sql). The rule IDs (R1, R2, ...) match the
   data-quality table in the report.

   Usage:  EXEC silver.load_silver;
============================================================================= */
USE DataWarehouse;
GO

CREATE OR ALTER PROCEDURE etl.log_start
    @batch_id UNIQUEIDENTIFIER, @layer VARCHAR(10), @table VARCHAR(128),
    @log_id INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO etl.load_log (batch_id, layer_name, table_name, started_at)
    VALUES (@batch_id, @layer, @table, SYSDATETIME());
    SET @log_id = SCOPE_IDENTITY();
END;
GO

CREATE OR ALTER PROCEDURE etl.log_end
    @log_id INT, @rows INT, @status VARCHAR(10) = 'OK', @err NVARCHAR(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE etl.load_log
       SET rows_loaded = @rows, finished_at = SYSDATETIME(),
           status = @status, error_message = @err
     WHERE log_id = @log_id;
END;
GO

CREATE OR ALTER PROCEDURE silver.load_silver
    @batch_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @batch_id IS NULL SET @batch_id = NEWID();
    DECLARE @log_id INT, @rows INT, @err NVARCHAR(4000);

    BEGIN TRY
        /* ---------------------------------------------------------------
           silver.crm_cust_info
           R1  drop rows with NULL cst_id
           R2  keep only the most recent record per cst_id (duplicates)
           R3  trim leading/trailing spaces from names
           R4  decode marital status  S/M  -> Single/Married, else 'n/a'
           R5  decode gender          F/M  -> Female/Male,    else 'n/a'
        --------------------------------------------------------------- */
        EXEC etl.log_start @batch_id, 'silver', 'silver.crm_cust_info', @log_id OUTPUT;
        TRUNCATE TABLE silver.crm_cust_info;
        INSERT INTO silver.crm_cust_info
            (cst_id, cst_key, cst_firstname, cst_lastname,
             cst_marital_status, cst_gndr, cst_create_date)
        SELECT cst_id,
               TRIM(cst_key),
               TRIM(cst_firstname),
               TRIM(cst_lastname),
               CASE UPPER(TRIM(cst_marital_status))
                    WHEN 'S' THEN 'Single'
                    WHEN 'M' THEN 'Married'
                    ELSE 'n/a' END,
               CASE UPPER(TRIM(cst_gndr))
                    WHEN 'F' THEN 'Female'
                    WHEN 'M' THEN 'Male'
                    ELSE 'n/a' END,
               cst_create_date
        FROM (
            SELECT *,
                   ROW_NUMBER() OVER (PARTITION BY cst_id
                                      ORDER BY cst_create_date DESC) AS rn
            FROM bronze.crm_cust_info
            WHERE cst_id IS NOT NULL
        ) AS t
        WHERE rn = 1;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;

        /* ---------------------------------------------------------------
           silver.crm_prd_info
           R6  split prd_key: first 5 chars -> cat_id ('-' -> '_'),
               remainder -> product key used by sales
           R7  missing cost -> 0
           R8  decode product line M/R/S/T, else 'n/a'
           R9  rebuild end dates: end = next version's start - 1 day
               (source end dates were earlier than start dates)
        --------------------------------------------------------------- */
        EXEC etl.log_start @batch_id, 'silver', 'silver.crm_prd_info', @log_id OUTPUT;
        TRUNCATE TABLE silver.crm_prd_info;
        INSERT INTO silver.crm_prd_info
            (prd_id, cat_id, prd_key, prd_nm, prd_cost, prd_line,
             prd_start_dt, prd_end_dt)
        SELECT prd_id,
               REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_'),
               SUBSTRING(prd_key, 7, LEN(prd_key)),
               TRIM(prd_nm),
               ISNULL(prd_cost, 0),
               CASE UPPER(TRIM(prd_line))
                    WHEN 'M' THEN 'Mountain'
                    WHEN 'R' THEN 'Road'
                    WHEN 'S' THEN 'Other Sales'
                    WHEN 'T' THEN 'Touring'
                    ELSE 'n/a' END,
               CAST(prd_start_dt AS DATE),
               CAST(DATEADD(DAY, -1,
                    LEAD(prd_start_dt) OVER (PARTITION BY SUBSTRING(prd_key, 7, LEN(prd_key))
                                             ORDER BY prd_start_dt)) AS DATE)
        FROM bronze.crm_prd_info;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;

        /* ---------------------------------------------------------------
           silver.crm_sales_details
           R10 yyyymmdd integers -> DATE; 0 or wrong length -> NULL
           R11 sales missing, <= 0, or <> quantity * |price| -> recompute
           R12 price missing or <= 0 -> derive from sales / quantity
        --------------------------------------------------------------- */
        EXEC etl.log_start @batch_id, 'silver', 'silver.crm_sales_details', @log_id OUTPUT;
        TRUNCATE TABLE silver.crm_sales_details;
        INSERT INTO silver.crm_sales_details
            (sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_ship_dt,
             sls_due_dt, sls_sales, sls_quantity, sls_price)
        SELECT sls_ord_num,
               sls_prd_key,
               sls_cust_id,
               CASE WHEN sls_order_dt <= 0 OR LEN(sls_order_dt) <> 8 THEN NULL
                    ELSE TRY_CAST(CAST(sls_order_dt AS VARCHAR(8)) AS DATE) END,
               CASE WHEN sls_ship_dt  <= 0 OR LEN(sls_ship_dt)  <> 8 THEN NULL
                    ELSE TRY_CAST(CAST(sls_ship_dt  AS VARCHAR(8)) AS DATE) END,
               CASE WHEN sls_due_dt   <= 0 OR LEN(sls_due_dt)   <> 8 THEN NULL
                    ELSE TRY_CAST(CAST(sls_due_dt   AS VARCHAR(8)) AS DATE) END,
               CASE WHEN sls_sales IS NULL OR sls_sales <= 0
                         OR sls_sales <> sls_quantity * ABS(sls_price)
                    THEN sls_quantity * ABS(sls_price)
                    ELSE sls_sales END,
               sls_quantity,
               CASE WHEN sls_price IS NULL OR sls_price <= 0
                    THEN sls_sales / NULLIF(sls_quantity, 0)
                    ELSE sls_price END
        FROM bronze.crm_sales_details;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;

        /* ---------------------------------------------------------------
           silver.erp_cust_az12
           R13 strip the 'NAS' prefix so cid matches CRM cst_key
           R14 birth dates in the future -> NULL
           R15 normalise gender spellings (F, Female, ' F ', ...) 
        --------------------------------------------------------------- */
        EXEC etl.log_start @batch_id, 'silver', 'silver.erp_cust_az12', @log_id OUTPUT;
        TRUNCATE TABLE silver.erp_cust_az12;
        INSERT INTO silver.erp_cust_az12 (cid, bdate, gen)
        SELECT CASE WHEN cid LIKE 'NAS%' THEN SUBSTRING(cid, 4, LEN(cid)) ELSE cid END,
               CASE WHEN bdate > CAST(GETDATE() AS DATE) THEN NULL ELSE bdate END,
               CASE WHEN UPPER(TRIM(gen)) IN ('F', 'FEMALE') THEN 'Female'
                    WHEN UPPER(TRIM(gen)) IN ('M', 'MALE')   THEN 'Male'
                    ELSE 'n/a' END
        FROM bronze.erp_cust_az12;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;

        /* ---------------------------------------------------------------
           silver.erp_loc_a101
           R16 remove '-' from cid so it matches CRM cst_key
           R17 map country codes (DE, US, USA) to full names; blank -> 'n/a'
        --------------------------------------------------------------- */
        EXEC etl.log_start @batch_id, 'silver', 'silver.erp_loc_a101', @log_id OUTPUT;
        TRUNCATE TABLE silver.erp_loc_a101;
        INSERT INTO silver.erp_loc_a101 (cid, cntry)
        SELECT REPLACE(cid, '-', ''),
               CASE WHEN TRIM(cntry) = 'DE'            THEN 'Germany'
                    WHEN TRIM(cntry) IN ('US', 'USA')  THEN 'United States'
                    WHEN cntry IS NULL OR TRIM(cntry) = '' THEN 'n/a'
                    ELSE TRIM(cntry) END
        FROM bronze.erp_loc_a101;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;

        /* ---------------------------------------------------------------
           silver.erp_px_cat_g1v2  (already clean; trimmed only)
        --------------------------------------------------------------- */
        EXEC etl.log_start @batch_id, 'silver', 'silver.erp_px_cat_g1v2', @log_id OUTPUT;
        TRUNCATE TABLE silver.erp_px_cat_g1v2;
        INSERT INTO silver.erp_px_cat_g1v2 (id, cat, subcat, maintenance)
        SELECT TRIM(id), TRIM(cat), TRIM(subcat), TRIM(maintenance)
        FROM bronze.erp_px_cat_g1v2;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_MESSAGE();
        IF @log_id IS NOT NULL EXEC etl.log_end @log_id, NULL, 'FAILED', @err;
        THROW;
    END CATCH;
END;
GO
