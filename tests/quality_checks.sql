/* =============================================================================
   quality_checks.sql
   Post-load assertions. Each row is one check; "failing_rows" must be 0
   for every check marked must_be_zero = 1. The rest are informational
   counts reported in the paper (they describe the source, not a bug).
============================================================================= */
USE DataWarehouse;
GO
SET NOCOUNT ON;

SELECT check_id, layer, description, failing_rows, must_be_zero,
       CASE WHEN must_be_zero = 1 AND failing_rows > 0 THEN 'FAIL'
            WHEN must_be_zero = 1 THEN 'PASS' ELSE 'INFO' END AS result
FROM (
 SELECT 'S01','silver','Duplicate or NULL cst_id in crm_cust_info',
    (SELECT COUNT(*) FROM (SELECT cst_id FROM silver.crm_cust_info
                           GROUP BY cst_id HAVING COUNT(*) > 1 OR cst_id IS NULL) x), 1
 UNION ALL
 SELECT 'S02','silver','Names with leading/trailing spaces',
    (SELECT COUNT(*) FROM silver.crm_cust_info
     WHERE cst_firstname <> TRIM(cst_firstname) OR cst_lastname <> TRIM(cst_lastname)), 1
 UNION ALL
 SELECT 'S03','silver','Product versions whose end date precedes start date',
    (SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_end_dt < prd_start_dt), 1
 UNION ALL
 SELECT 'S04','silver','Negative or NULL product cost',
    (SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_cost IS NULL OR prd_cost < 0), 1
 UNION ALL
 SELECT 'S05','silver','Sales <> quantity x price, or NULL / non-positive',
    (SELECT COUNT(*) FROM silver.crm_sales_details
     WHERE sls_sales IS NULL OR sls_price IS NULL OR sls_sales <= 0 OR sls_price <= 0
        OR sls_sales <> sls_quantity * sls_price), 1
 UNION ALL
 SELECT 'S06','silver','Order date after ship or due date',
    (SELECT COUNT(*) FROM silver.crm_sales_details
     WHERE sls_order_dt > sls_ship_dt OR sls_order_dt > sls_due_dt), 1
 UNION ALL
 SELECT 'S07','silver','Sales lines with unusable order date (set to NULL)',
    (SELECT COUNT(*) FROM silver.crm_sales_details WHERE sls_order_dt IS NULL), 0
 UNION ALL
 SELECT 'S08','silver','ERP birth dates in the future',
    (SELECT COUNT(*) FROM silver.erp_cust_az12 WHERE bdate > GETDATE()), 1
 UNION ALL
 SELECT 'S09','silver','ERP birth dates before 1924 (kept, flagged)',
    (SELECT COUNT(*) FROM silver.erp_cust_az12 WHERE bdate < '1924-01-01'), 0
 UNION ALL
 SELECT 'S10','silver','Non-standard gender values in ERP',
    (SELECT COUNT(*) FROM silver.erp_cust_az12 WHERE gen NOT IN ('Male','Female','n/a')), 1
 UNION ALL
 SELECT 'S11','silver','Country codes left unmapped (length <= 3)',
    (SELECT COUNT(*) FROM silver.erp_loc_a101 WHERE LEN(cntry) <= 3 AND cntry <> 'n/a'), 1
 UNION ALL
 SELECT 'G01','gold','Duplicate customer_key in dim_customers',
    (SELECT COUNT(*) - COUNT(DISTINCT customer_key) FROM gold.dim_customers), 1
 UNION ALL
 SELECT 'G02','gold','Duplicate product_number in dim_products',
    (SELECT COUNT(*) - COUNT(DISTINCT product_number) FROM gold.dim_products), 1
 UNION ALL
 SELECT 'G03','gold','Fact rows pointing at the unknown customer (-1)',
    (SELECT COUNT(*) FROM gold.fact_sales WHERE customer_key = -1), 1
 UNION ALL
 SELECT 'G04','gold','Fact rows pointing at the unknown product (-1)',
    (SELECT COUNT(*) FROM gold.fact_sales WHERE product_key = -1), 1
 UNION ALL
 SELECT 'G05','gold','Fact rows lost between silver and gold',
    (SELECT (SELECT COUNT(*) FROM silver.crm_sales_details)
          - (SELECT COUNT(*) FROM gold.fact_sales)), 1
 UNION ALL
 SELECT 'G06','gold','Revenue lost between silver and gold',
    (SELECT (SELECT ISNULL(SUM(CAST(sls_sales AS BIGINT)),0) FROM silver.crm_sales_details)
          - (SELECT ISNULL(SUM(CAST(sales_amount AS BIGINT)),0) FROM gold.fact_sales)), 1
 UNION ALL
 SELECT 'G07','gold','Customers with gender still unknown after CRM+ERP merge',
    (SELECT COUNT(*) FROM gold.dim_customers WHERE gender = 'n/a' AND customer_key > 0), 0
 UNION ALL
 SELECT 'G08','gold','Customers with no country in ERP',
    (SELECT COUNT(*) FROM gold.dim_customers WHERE country = 'n/a' AND customer_key > 0), 0
 UNION ALL
 SELECT 'G09','gold','Products with no ERP category (CO_PE prefix)',
    (SELECT COUNT(*) FROM gold.dim_products WHERE category = 'n/a' AND product_key > 0), 0
) AS c(check_id, layer, description, failing_rows, must_be_zero)
ORDER BY check_id;
GO
