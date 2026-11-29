/* =============================================================================
   run_all.sql  -  builds the whole warehouse in one go.

   Open in SSMS, switch on Query > SQLCMD Mode, set the two variables below,
   then Execute. Total runtime on a laptop is well under a minute.
============================================================================= */
:setvar repo  "C:\Warehouse"
:setvar data  "C:\Warehouse\Data\"

:r $(repo)\scripts\00_init_database.sql
:r $(repo)\scripts\bronze\01_ddl_bronze.sql
:r $(repo)\scripts\bronze\02_proc_load_bronze.sql
:r $(repo)\scripts\silver\03_ddl_silver.sql
:r $(repo)\scripts\silver\04_proc_load_silver.sql
:r $(repo)\scripts\gold\05_ddl_gold.sql
:r $(repo)\scripts\gold\06_proc_load_gold.sql
GO

USE DataWarehouse;
GO
DECLARE @batch UNIQUEIDENTIFIER = NEWID();
EXEC bronze.load_bronze @data_path = N'$(data)', @batch_id = @batch;
EXEC silver.load_silver @batch_id = @batch;
EXEC gold.load_gold     @batch_id = @batch;

SELECT layer_name, table_name, rows_loaded, duration_ms, status
FROM etl.load_log
WHERE batch_id = @batch
ORDER BY log_id;
GO

:r $(repo)\tests\quality_checks.sql
