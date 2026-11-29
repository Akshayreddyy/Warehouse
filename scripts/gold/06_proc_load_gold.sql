/* =============================================================================
   06_proc_load_gold.sql
   gold.load_gold: silver -> star schema.

   Integration rules
     G1  CRM is the master for customer gender; ERP gender is used only when
         CRM has 'n/a'.
     G2  customers are matched to ERP on cst_key = cid (after R13 / R16).
     G3  only the current version of each product (prd_end_dt IS NULL) goes
         into dim_products; history stays in silver.
     G4  fact rows look up surrogate keys; a sales line whose customer or
         product cannot be found is logged, not silently dropped
         (key -1 = "unknown member").

   Usage:  EXEC gold.load_gold;
============================================================================= */
USE DataWarehouse;
GO

CREATE OR ALTER PROCEDURE gold.load_gold
    @batch_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @batch_id IS NULL SET @batch_id = NEWID();
    DECLARE @log_id INT, @rows INT, @err NVARCHAR(4000);

    BEGIN TRY
        /* Drop the columnstore first so the reload is a fast heap insert;
           it is rebuilt at the end. */
        IF EXISTS (SELECT 1 FROM sys.indexes
                   WHERE name = 'cci_fact_sales'
                     AND object_id = OBJECT_ID('gold.fact_sales'))
            DROP INDEX cci_fact_sales ON gold.fact_sales;
        TRUNCATE TABLE gold.fact_sales;

        /* ---------------- dim_date ---------------- */
        EXEC etl.log_start @batch_id, 'gold', 'gold.dim_date', @log_id OUTPUT;
        DELETE FROM gold.dim_date;
        DECLARE @d0 DATE, @d1 DATE;
        SELECT @d0 = DATEFROMPARTS(YEAR(MIN(d)), 1, 1),
               @d1 = DATEFROMPARTS(YEAR(MAX(d)), 12, 31)
        FROM (SELECT sls_order_dt AS d FROM silver.crm_sales_details
              UNION ALL SELECT sls_ship_dt FROM silver.crm_sales_details
              UNION ALL SELECT sls_due_dt  FROM silver.crm_sales_details) AS x;

        ;WITH n AS (
            SELECT TOP (DATEDIFF(DAY, @d0, @d1) + 1)
                   ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
            FROM sys.all_objects a CROSS JOIN sys.all_objects b
        ), d AS (SELECT DATEADD(DAY, i, @d0) AS full_date FROM n)
        INSERT INTO gold.dim_date
        SELECT CONVERT(INT, CONVERT(CHAR(8), full_date, 112)),
               full_date,
               YEAR(full_date),
               DATEPART(QUARTER, full_date),
               MONTH(full_date),
               DATENAME(MONTH, full_date),
               DAY(full_date),
               (DATEDIFF(DAY, '19000101', full_date) % 7) + 1,   -- 1900-01-01 was a Monday
               CASE WHEN (DATEDIFF(DAY, '19000101', full_date) % 7) >= 5 THEN 1 ELSE 0 END
        FROM d;
        SET @rows = @@ROWCOUNT;
        EXEC etl.log_end @log_id, @rows;

        /* ---------------- dim_customers ---------------- */
        EXEC etl.log_start @batch_id, 'gold', 'gold.dim_customers', @log_id OUTPUT;
        DELETE FROM gold.dim_customers;
        INSERT INTO gold.dim_customers
        SELECT ROW_NUMBER() OVER (ORDER BY ci.cst_id),
               ci.cst_id,
               ci.cst_key,
               ci.cst_firstname,
               ci.cst_lastname,
               ISNULL(la.cntry, 'n/a'),
               ci.cst_marital_status,
               CASE WHEN ci.cst_gndr <> 'n/a' THEN ci.cst_gndr          -- G1
                    ELSE ISNULL(ca.gen, 'n/a') END,
               ca.bdate,
               ci.cst_create_date
        FROM silver.crm_cust_info  AS ci
        LEFT JOIN silver.erp_cust_az12 AS ca ON ca.cid = ci.cst_key        -- G2
        LEFT JOIN silver.erp_loc_a101  AS la ON la.cid = ci.cst_key;
        SET @rows = @@ROWCOUNT;
        INSERT INTO gold.dim_customers (customer_key, customer_id, customer_number,
                                        first_name, last_name, country,
                                        marital_status, gender)
        VALUES (-1, -1, 'UNKNOWN', 'n/a', 'n/a', 'n/a', 'n/a', 'n/a');
        EXEC etl.log_end @log_id, @rows;

        /* ---------------- dim_products ---------------- */
        EXEC etl.log_start @batch_id, 'gold', 'gold.dim_products', @log_id OUTPUT;
        DELETE FROM gold.dim_products;
        INSERT INTO gold.dim_products
        SELECT ROW_NUMBER() OVER (ORDER BY pn.prd_start_dt, pn.prd_key),
               pn.prd_id,
               pn.prd_key,
               pn.prd_nm,
               pn.cat_id,
               ISNULL(pc.cat, 'n/a'),
               ISNULL(pc.subcat, 'n/a'),
               ISNULL(pc.maintenance, 'n/a'),
               pn.prd_cost,
               pn.prd_line,
               pn.prd_start_dt
        FROM silver.crm_prd_info AS pn
        LEFT JOIN silver.erp_px_cat_g1v2 AS pc ON pc.id = pn.cat_id
        WHERE pn.prd_end_dt IS NULL;                                       -- G3
        SET @rows = @@ROWCOUNT;
        INSERT INTO gold.dim_products (product_key, product_id, product_number,
                                       product_name, category_id, category,
                                       subcategory, maintenance, cost, product_line)
        VALUES (-1, -1, 'UNKNOWN', 'n/a', 'n/a', 'n/a', 'n/a', 'n/a', 0, 'n/a');
        EXEC etl.log_end @log_id, @rows;

        /* ---------------- fact_sales ---------------- */
        EXEC etl.log_start @batch_id, 'gold', 'gold.fact_sales', @log_id OUTPUT;
        INSERT INTO gold.fact_sales WITH (TABLOCK)
        SELECT sd.sls_ord_num,
               ISNULL(pr.product_key, -1),                                 -- G4
               ISNULL(cu.customer_key, -1),
               CONVERT(INT, CONVERT(CHAR(8), sd.sls_order_dt, 112)),
               CONVERT(INT, CONVERT(CHAR(8), sd.sls_ship_dt,  112)),
               CONVERT(INT, CONVERT(CHAR(8), sd.sls_due_dt,   112)),
               sd.sls_sales,
               sd.sls_quantity,
               sd.sls_price
        FROM silver.crm_sales_details AS sd
        LEFT JOIN gold.dim_products  AS pr ON pr.product_number = sd.sls_prd_key
        LEFT JOIN gold.dim_customers AS cu ON cu.customer_id    = sd.sls_cust_id;
        SET @rows = @@ROWCOUNT;

        CREATE CLUSTERED COLUMNSTORE INDEX cci_fact_sales ON gold.fact_sales;
        EXEC etl.log_end @log_id, @rows;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_MESSAGE();
        IF @log_id IS NOT NULL EXEC etl.log_end @log_id, NULL, 'FAILED', @err;
        THROW;
    END CATCH;
END;
GO
