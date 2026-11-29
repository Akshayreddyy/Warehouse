/* =============================================================================
   02_proc_load_bronze.sql
   bronze.load_bronze: truncate-and-reload of all six bronze tables from CSV.

   Usage:
       EXEC bronze.load_bronze @data_path = 'C:\Warehouse\Data\';

   The path must be readable by the SQL Server service account (not just by
   you). On Docker / Linux use something like '/var/opt/mssql/data/Warehouse/'.
   The files use LF line endings, hence ROWTERMINATOR = '0x0a'.
============================================================================= */
USE DataWarehouse;
GO

CREATE OR ALTER PROCEDURE bronze.load_bronze
    @data_path NVARCHAR(400),
    @batch_id  UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @batch_id IS NULL SET @batch_id = NEWID();
    IF RIGHT(@data_path, 1) NOT IN ('\', '/') SET @data_path += '\';

    DECLARE @files TABLE (seq INT, tbl SYSNAME, rel_path NVARCHAR(200));
    INSERT INTO @files VALUES
        (1, 'crm_cust_info',     'source_crm/cust_info.csv'),
        (2, 'crm_prd_info',      'source_crm/prd_info.csv'),
        (3, 'crm_sales_details', 'source_crm/sales_details.csv'),
        (4, 'erp_cust_az12',     'source_erp/CUST_AZ12.csv'),
        (5, 'erp_loc_a101',      'source_erp/LOC_A101.csv'),
        (6, 'erp_px_cat_g1v2',   'source_erp/PX_CAT_G1V2.csv');

    DECLARE @seq INT = 1, @tbl SYSNAME, @file NVARCHAR(600),
            @sql NVARCHAR(MAX), @log_id INT, @rows INT;

    WHILE @seq <= 6
    BEGIN
        SELECT @tbl = tbl,
               @file = @data_path + CASE WHEN @data_path LIKE '%/%'
                                         THEN rel_path
                                         ELSE REPLACE(rel_path, '/', '\') END
        FROM @files WHERE seq = @seq;

        INSERT INTO etl.load_log (batch_id, layer_name, table_name, started_at)
        VALUES (@batch_id, 'bronze', 'bronze.' + @tbl, SYSDATETIME());
        SET @log_id = SCOPE_IDENTITY();

        BEGIN TRY
            SET @sql = N'TRUNCATE TABLE bronze.' + QUOTENAME(@tbl) + N';
                BULK INSERT bronze.' + QUOTENAME(@tbl) + N'
                FROM ''' + REPLACE(@file, '''', '''''') + N'''
                WITH (FIRSTROW = 2,
                      FIELDTERMINATOR = '','',
                      ROWTERMINATOR = ''0x0a'',
                      CODEPAGE = ''65001'',
                      KEEPNULLS,
                      TABLOCK);
                SELECT @r = COUNT(*) FROM bronze.' + QUOTENAME(@tbl) + N';';
            EXEC sp_executesql @sql, N'@r INT OUTPUT', @r = @rows OUTPUT;

            UPDATE etl.load_log
               SET rows_loaded = @rows, finished_at = SYSDATETIME(), status = 'OK'
             WHERE log_id = @log_id;
            PRINT CONCAT('bronze.', @tbl, ': ', @rows, ' rows');
        END TRY
        BEGIN CATCH
            UPDATE etl.load_log
               SET finished_at = SYSDATETIME(), status = 'FAILED',
                   error_message = ERROR_MESSAGE()
             WHERE log_id = @log_id;
            THROW;
        END CATCH;

        SET @seq += 1;
    END;
END;
GO
