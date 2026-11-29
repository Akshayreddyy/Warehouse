# CRM + ERP Sales Data Warehouse (SQL Server)

A three-layer (bronze → silver → gold) data warehouse that turns six raw CSV
exports from a CRM and an ERP system into a star schema ready for reporting.

Authors: Akshay Reddy Karasani, Ava Laulign. Worcester Polytechnic Institute, Database Management Systems.

## What it does

| Layer  | Schema   | Purpose | Built by |
|--------|----------|---------|----------|
| Bronze | `bronze` | Raw copy of each CSV, loaded with `BULK INSERT` | `bronze.load_bronze` |
| Silver | `silver` | Typed, cleaned, de-duplicated, keys aligned (rules R1–R17) | `silver.load_silver` |
| Gold   | `gold`   | Star schema: `fact_sales`, `dim_customers`, `dim_products`, `dim_date` | `gold.load_gold` |
| Audit  | `etl`    | `etl.load_log`: rows, duration and status for every table load | all procedures |

Highlights

- One script rebuilds everything from the CSV files and then runs 20 quality checks.
- Key alignment raises CRM→ERP customer matching from 40.3% / 0% to 100% / 100%.
- Gold layer uses integer surrogate keys, an "unknown member" row (key -1) and a
  clustered columnstore fact table.
- A benchmark compares the star schema with query-time integration on five report
  queries and verifies both return identical answers.

## Repository layout

```
Data/                      six source CSV files (source_crm/, source_erp/)
scripts/
  00_init_database.sql     database, schemas, etl.load_log   (drops the DB!)
  bronze/01_ddl_bronze.sql
  bronze/02_proc_load_bronze.sql
  silver/03_ddl_silver.sql
  silver/04_proc_load_silver.sql
  gold/05_ddl_gold.sql
  gold/06_proc_load_gold.sql
  run_all.sql              runs all of the above, then the quality checks
tests/quality_checks.sql   15 must-be-zero assertions + 5 informational counts
benchmark/07_scale_up.sql  optional: multiply sales 20x for the scalability run
benchmark/08_benchmark.sql baseline vs star schema timing harness
docs/*.drawio              architecture, data flow, integration model, star schema
```

## How to run (SQL Server 2017+ and SSMS)

1. Copy the repository to `C:\Warehouse` (or anywhere the SQL Server service account can read).
2. Open `scripts/run_all.sql` in SSMS, turn on **Query → SQLCMD Mode**, check the two
   paths at the top, and press Execute.
3. The last two result grids show the load log and the quality checks. Every
   check marked `must_be_zero = 1` should say `PASS`.
4. Benchmark: open `benchmark/08_benchmark.sql` and Execute. Copy both result grids.
   Then run `07_scale_up.sql`, run `08_benchmark.sql` again, and copy grid 2.
   To go back to the real data: `EXEC silver.load_silver; EXEC gold.load_gold;`

On Docker/Linux SQL Server, copy `Data/` into the container (for example
`/var/opt/mssql/data/Warehouse/Data/`) and use that path.

## Data and credit

The source files are the public CRM/ERP sample from
[DataWithBaraa/sql-data-warehouse-project](https://github.com/DataWithBaraa/sql-data-warehouse-project)
(MIT License), derived from Microsoft AdventureWorks.
