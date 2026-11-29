/* =============================================================================
   00_init_database.sql
   Creates the DataWarehouse database, the three medallion schemas
   (bronze, silver, gold) and the shared ETL audit log.

   WARNING: this script drops and recreates the DataWarehouse database.
   Every table and every row in it is lost. Run it only on a dev/class box.
============================================================================= */
USE master;
GO

IF DB_ID('DataWarehouse') IS NOT NULL
BEGIN
    ALTER DATABASE DataWarehouse SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE DataWarehouse;
END;
GO

CREATE DATABASE DataWarehouse;
GO

-- Simple recovery keeps the log small during repeated full reloads.
ALTER DATABASE DataWarehouse SET RECOVERY SIMPLE;
GO

USE DataWarehouse;
GO

CREATE SCHEMA bronze;   -- raw landing zone, mirrors the CSV files
GO
CREATE SCHEMA silver;   -- cleaned, typed, conformed copies of the sources
GO
CREATE SCHEMA gold;     -- business-ready star schema
GO
CREATE SCHEMA etl;      -- audit log and helper objects
GO

/* One row per table load. Every load procedure writes here so that run
   times and row counts can be reported without re-running anything. */
CREATE TABLE etl.load_log (
    log_id         INT IDENTITY(1,1) PRIMARY KEY,
    batch_id       UNIQUEIDENTIFIER NOT NULL,
    layer_name     VARCHAR(10)      NOT NULL,
    table_name     VARCHAR(128)     NOT NULL,
    rows_loaded    INT              NULL,
    started_at     DATETIME2(3)     NOT NULL,
    finished_at    DATETIME2(3)     NULL,
    duration_ms    AS DATEDIFF(MILLISECOND, started_at, finished_at),
    status         VARCHAR(10)      NOT NULL DEFAULT 'RUNNING',
    error_message  NVARCHAR(4000)   NULL
);
GO
