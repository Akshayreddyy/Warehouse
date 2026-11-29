/* =============================================================================
   07_scale_up.sql   (optional, for the scalability experiment)
   Multiplies silver.crm_sales_details by @factor (default 20, about 1.2 M
   rows) by cloning every order line with a suffixed order number, then
   rebuilds the gold layer from it. Customers and products are unchanged, so
   the answers scale linearly and stay comparable.

   To go back to the real data:  EXEC silver.load_silver; EXEC gold.load_gold;
============================================================================= */
USE DataWarehouse;
GO
SET NOCOUNT ON;

DECLARE @factor INT = 20;

EXEC silver.load_silver;   -- start from the clean 1x copy

;WITH n AS (
    SELECT TOP (@factor - 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS i
    FROM sys.all_objects
)
INSERT INTO silver.crm_sales_details WITH (TABLOCK)
    (sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_ship_dt,
     sls_due_dt, sls_sales, sls_quantity, sls_price)
SELECT sd.sls_ord_num + '-' + CAST(n.i AS VARCHAR(4)),
       sd.sls_prd_key, sd.sls_cust_id, sd.sls_order_dt, sd.sls_ship_dt,
       sd.sls_due_dt, sd.sls_sales, sd.sls_quantity, sd.sls_price
FROM silver.crm_sales_details sd
CROSS JOIN n;

EXEC gold.load_gold;

SELECT COUNT(*) AS silver_sales_rows FROM silver.crm_sales_details;
SELECT COUNT(*) AS gold_fact_rows    FROM gold.fact_sales;
GO
