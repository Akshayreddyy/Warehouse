/* =============================================================================
   08_benchmark.sql
   Measures the five report queries two ways:

     BASELINE  query-time integration over the silver tables: NVARCHAR
               business keys, CRM and ERP joined on every query, heap tables,
               no indexes. This is what the project looked like before the
               gold layer existed.
     STAR      the same questions answered from the gold star schema
               (integer surrogate keys, pre-joined dimensions, clustered
               columnstore on the fact table).

   Both variants return identical answers (checked at the end).
   Each query runs once to warm the cache, then @runs timed times.
   Elapsed time, CPU time and logical reads are taken from this session's
   own row in sys.dm_exec_requests, so no special permission is needed.

   Run it in SSMS after run_all.sql. Optional: run 07_scale_up.sql first to
   test at 20x volume. Paste the two result grids back for the report.
============================================================================= */
USE DataWarehouse;
GO
SET NOCOUNT ON;

DECLARE @runs INT = 10;

DROP TABLE IF EXISTS #queries;
CREATE TABLE #queries (qid VARCHAR(3), variant VARCHAR(10), title NVARCHAR(100), sql NVARCHAR(MAX));

/* ---------- Q1 revenue by year and product category ---------- */
INSERT INTO #queries VALUES ('Q1', 'BASELINE', N'Revenue by year and category', N'
SELECT CAST(YEAR(sd.sls_order_dt) AS NVARCHAR(100)), ISNULL(pc.cat, ''n/a''), SUM(sd.sls_sales)
FROM silver.crm_sales_details sd
JOIN silver.crm_prd_info pn ON pn.prd_key = sd.sls_prd_key AND pn.prd_end_dt IS NULL
LEFT JOIN silver.erp_px_cat_g1v2 pc ON pc.id = pn.cat_id
GROUP BY YEAR(sd.sls_order_dt), ISNULL(pc.cat, ''n/a'')');
INSERT INTO #queries VALUES ('Q1', 'STAR', N'Revenue by year and category', N'
SELECT CAST(d.[year] AS NVARCHAR(100)), p.category, SUM(f.sales_amount)
FROM gold.fact_sales f
JOIN gold.dim_products p ON p.product_key = f.product_key
LEFT JOIN gold.dim_date d ON d.date_key = f.order_date_key
GROUP BY d.[year], p.category');

/* ---------- Q2 top 10 customers by revenue, with country ---------- */
INSERT INTO #queries VALUES ('Q2', 'BASELINE', N'Top 10 customers by revenue', N'
SELECT TOP (10) ci.cst_key, ISNULL(la.cntry, ''n/a''), SUM(sd.sls_sales)
FROM silver.crm_sales_details sd
JOIN silver.crm_cust_info ci ON ci.cst_id = sd.sls_cust_id
LEFT JOIN silver.erp_loc_a101 la ON la.cid = ci.cst_key
GROUP BY ci.cst_key, ISNULL(la.cntry, ''n/a'')
ORDER BY SUM(sd.sls_sales) DESC, ci.cst_key');
INSERT INTO #queries VALUES ('Q2', 'STAR', N'Top 10 customers by revenue', N'
SELECT TOP (10) c.customer_number, c.country, SUM(f.sales_amount)
FROM gold.fact_sales f
JOIN gold.dim_customers c ON c.customer_key = f.customer_key
GROUP BY c.customer_number, c.country
ORDER BY SUM(f.sales_amount) DESC, c.customer_number');

/* ---------- Q3 revenue by country and gender ---------- */
INSERT INTO #queries VALUES ('Q3', 'BASELINE', N'Revenue by country and gender', N'
SELECT ISNULL(la.cntry, ''n/a''),
       CASE WHEN ci.cst_gndr <> ''n/a'' THEN ci.cst_gndr ELSE ISNULL(ca.gen, ''n/a'') END,
       SUM(sd.sls_sales)
FROM silver.crm_sales_details sd
JOIN silver.crm_cust_info ci ON ci.cst_id = sd.sls_cust_id
LEFT JOIN silver.erp_cust_az12 ca ON ca.cid = ci.cst_key
LEFT JOIN silver.erp_loc_a101  la ON la.cid = ci.cst_key
GROUP BY ISNULL(la.cntry, ''n/a''),
         CASE WHEN ci.cst_gndr <> ''n/a'' THEN ci.cst_gndr ELSE ISNULL(ca.gen, ''n/a'') END');
INSERT INTO #queries VALUES ('Q3', 'STAR', N'Revenue by country and gender', N'
SELECT c.country, c.gender, SUM(f.sales_amount)
FROM gold.fact_sales f
JOIN gold.dim_customers c ON c.customer_key = f.customer_key
GROUP BY c.country, c.gender');

/* ---------- Q4 monthly revenue, Mountain line, 2013 ---------- */
INSERT INTO #queries VALUES ('Q4', 'BASELINE', N'Monthly revenue, Mountain line, 2013', N'
SELECT CAST(MONTH(sd.sls_order_dt) AS NVARCHAR(100)), N''Mountain'', SUM(sd.sls_sales)
FROM silver.crm_sales_details sd
JOIN silver.crm_prd_info pn ON pn.prd_key = sd.sls_prd_key AND pn.prd_end_dt IS NULL
WHERE pn.prd_line = ''Mountain'' AND sd.sls_order_dt >= ''20130101'' AND sd.sls_order_dt < ''20140101''
GROUP BY MONTH(sd.sls_order_dt)');
INSERT INTO #queries VALUES ('Q4', 'STAR', N'Monthly revenue, Mountain line, 2013', N'
SELECT CAST(d.[month] AS NVARCHAR(100)), N''Mountain'', SUM(f.sales_amount)
FROM gold.fact_sales f
JOIN gold.dim_products p ON p.product_key = f.product_key
JOIN gold.dim_date d     ON d.date_key    = f.order_date_key
WHERE p.product_line = ''Mountain'' AND f.order_date_key BETWEEN 20130101 AND 20131231
GROUP BY d.[month]');

/* ---------- Q5 average days to ship, by subcategory ---------- */
INSERT INTO #queries VALUES ('Q5', 'BASELINE', N'Average days to ship by subcategory', N'
SELECT ISNULL(pc.subcat, ''n/a''), N''-'',
       AVG(CAST(DATEDIFF(DAY, sd.sls_order_dt, sd.sls_ship_dt) AS DECIMAL(19,2)))
FROM silver.crm_sales_details sd
JOIN silver.crm_prd_info pn ON pn.prd_key = sd.sls_prd_key AND pn.prd_end_dt IS NULL
LEFT JOIN silver.erp_px_cat_g1v2 pc ON pc.id = pn.cat_id
WHERE sd.sls_order_dt IS NOT NULL
GROUP BY ISNULL(pc.subcat, ''n/a'')');
INSERT INTO #queries VALUES ('Q5', 'STAR', N'Average days to ship by subcategory', N'
SELECT p.subcategory, N''-'',
       AVG(CAST(DATEDIFF(DAY, od.full_date, sh.full_date) AS DECIMAL(19,2)))
FROM gold.fact_sales f
JOIN gold.dim_products p ON p.product_key = f.product_key
JOIN gold.dim_date od    ON od.date_key   = f.order_date_key
JOIN gold.dim_date sh    ON sh.date_key   = f.ship_date_key
GROUP BY p.subcategory');

/* ---------- timing harness ---------- */
DROP TABLE IF EXISTS #sink;
CREATE TABLE #sink (k1 NVARCHAR(100), k2 NVARCHAR(100), v DECIMAL(19,2));
DROP TABLE IF EXISTS #answers;
CREATE TABLE #answers (qid VARCHAR(3), variant VARCHAR(10), k1 NVARCHAR(100), k2 NVARCHAR(100), v DECIMAL(19,2));
DROP TABLE IF EXISTS #timings;
CREATE TABLE #timings (qid VARCHAR(3), variant VARCHAR(10), run INT,
                       elapsed_ms DECIMAL(12,3), cpu_ms INT, logical_reads BIGINT);

DECLARE @qid VARCHAR(3), @variant VARCHAR(10), @sql NVARCHAR(MAX), @run INT,
        @t0 DATETIME2(7), @t1 DATETIME2(7),
        @cpu0 INT, @cpu1 INT, @lr0 BIGINT, @lr1 BIGINT;

DECLARE qc CURSOR LOCAL FAST_FORWARD FOR
    SELECT qid, variant, N'INSERT INTO #sink ' + sql FROM #queries ORDER BY qid, variant;
OPEN qc;
FETCH NEXT FROM qc INTO @qid, @variant, @sql;
WHILE @@FETCH_STATUS = 0
BEGIN
    -- warm-up run; also keep its answer for the equivalence check
    TRUNCATE TABLE #sink;
    EXEC sp_executesql @sql;
    INSERT INTO #answers SELECT @qid, @variant, k1, k2, v FROM #sink;

    SET @run = 1;
    WHILE @run <= @runs
    BEGIN
        TRUNCATE TABLE #sink;
        SELECT @cpu0 = cpu_time, @lr0 = logical_reads
          FROM sys.dm_exec_requests WHERE session_id = @@SPID;
        SET @t0 = SYSDATETIME();
        EXEC sp_executesql @sql;
        SET @t1 = SYSDATETIME();
        SELECT @cpu1 = cpu_time, @lr1 = logical_reads
          FROM sys.dm_exec_requests WHERE session_id = @@SPID;

        INSERT INTO #timings VALUES (@qid, @variant, @run,
            DATEDIFF_BIG(MICROSECOND, @t0, @t1) / 1000.0, @cpu1 - @cpu0, @lr1 - @lr0);
        SET @run += 1;
    END;
    FETCH NEXT FROM qc INTO @qid, @variant, @sql;
END;
CLOSE qc; DEALLOCATE qc;

/* ---------- result grid 1: per query ---------- */
;WITH med AS (
    SELECT DISTINCT qid, variant,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY elapsed_ms)
               OVER (PARTITION BY qid, variant) AS median_ms
    FROM #timings
), agg AS (
    SELECT qid, variant, AVG(CAST(cpu_ms AS DECIMAL(12,2))) AS avg_cpu_ms,
           AVG(logical_reads) AS avg_reads
    FROM #timings GROUP BY qid, variant
)
SELECT b.qid,
       q.title,
       (SELECT COUNT(*) FROM silver.crm_sales_details) AS fact_rows,
       CAST(b.median_ms AS DECIMAL(10,2))  AS baseline_median_ms,
       CAST(s.median_ms AS DECIMAL(10,2))  AS star_median_ms,
       CAST(100.0 * (b.median_ms - s.median_ms) / NULLIF(b.median_ms, 0) AS DECIMAL(5,1)) AS time_saved_pct,
       ab.avg_cpu_ms AS baseline_cpu_ms, as_.avg_cpu_ms AS star_cpu_ms,
       ab.avg_reads  AS baseline_reads,  as_.avg_reads  AS star_reads
FROM med b
JOIN med s  ON s.qid = b.qid AND s.variant = 'STAR'
JOIN agg ab ON ab.qid = b.qid AND ab.variant = 'BASELINE'
JOIN agg as_ ON as_.qid = b.qid AND as_.variant = 'STAR'
JOIN (SELECT DISTINCT qid, title FROM #queries) q ON q.qid = b.qid
WHERE b.variant = 'BASELINE'
ORDER BY b.qid;

/* ---------- result grid 2: whole workload + answer check ---------- */
;WITH med AS (
    SELECT DISTINCT qid, variant,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY elapsed_ms)
               OVER (PARTITION BY qid, variant) AS median_ms
    FROM #timings
)
SELECT CAST(SUM(CASE WHEN variant = 'BASELINE' THEN median_ms END) AS DECIMAL(10,2)) AS baseline_total_ms,
       CAST(SUM(CASE WHEN variant = 'STAR'     THEN median_ms END) AS DECIMAL(10,2)) AS star_total_ms,
       CAST(100.0 * (SUM(CASE WHEN variant = 'BASELINE' THEN median_ms END)
                   - SUM(CASE WHEN variant = 'STAR'     THEN median_ms END))
            / NULLIF(SUM(CASE WHEN variant = 'BASELINE' THEN median_ms END), 0) AS DECIMAL(5,1))
           AS workload_time_saved_pct,
       (SELECT COUNT(*) FROM (
            SELECT qid, k1, k2, v FROM #answers WHERE variant = 'BASELINE'
            EXCEPT
            SELECT qid, k1, k2, v FROM #answers WHERE variant = 'STAR') x) AS answer_mismatches,
       @@VERSION AS sql_server_version
FROM med;
GO
