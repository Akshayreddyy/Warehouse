/* =============================================================================
   05_ddl_gold.sql
   Gold layer: a star schema built for analysis.

       gold.dim_customers   one row per customer (CRM + 2 ERP tables merged)
       gold.dim_products    one row per *current* product version
       gold.dim_date        calendar, one row per day
       gold.fact_sales      one row per order line, integer foreign keys

   Physical design choices (these are what the benchmark measures):
     * integer surrogate keys instead of NVARCHAR business keys
     * attributes pre-joined into the dimensions (no ERP joins at query time)
     * clustered columnstore index on the fact table
     * clustered B-tree indexes on dimension surrogate keys
============================================================================= */
USE DataWarehouse;
GO

DROP TABLE IF EXISTS gold.fact_sales;
DROP TABLE IF EXISTS gold.dim_customers;
DROP TABLE IF EXISTS gold.dim_products;
DROP TABLE IF EXISTS gold.dim_date;
GO

CREATE TABLE gold.dim_customers (
    customer_key     INT           NOT NULL,
    customer_id      INT           NOT NULL,
    customer_number  NVARCHAR(50)  NOT NULL,
    first_name       NVARCHAR(50),
    last_name        NVARCHAR(50),
    country          NVARCHAR(50),
    marital_status   NVARCHAR(50),
    gender           NVARCHAR(50),
    birthdate        DATE,
    create_date      DATE,
    CONSTRAINT pk_dim_customers PRIMARY KEY CLUSTERED (customer_key)
);
CREATE UNIQUE NONCLUSTERED INDEX ux_dim_customers_id ON gold.dim_customers (customer_id);
GO

CREATE TABLE gold.dim_products (
    product_key      INT           NOT NULL,
    product_id       INT           NOT NULL,
    product_number   NVARCHAR(50)  NOT NULL,
    product_name     NVARCHAR(50),
    category_id      NVARCHAR(50),
    category         NVARCHAR(50),
    subcategory      NVARCHAR(50),
    maintenance      NVARCHAR(50),
    cost             INT,
    product_line     NVARCHAR(50),
    start_date       DATE,
    CONSTRAINT pk_dim_products PRIMARY KEY CLUSTERED (product_key)
);
CREATE UNIQUE NONCLUSTERED INDEX ux_dim_products_number ON gold.dim_products (product_number);
GO

CREATE TABLE gold.dim_date (
    date_key       INT          NOT NULL,   -- yyyymmdd
    full_date      DATE         NOT NULL,
    [year]         SMALLINT     NOT NULL,
    [quarter]      TINYINT      NOT NULL,
    [month]        TINYINT      NOT NULL,
    month_name     NVARCHAR(10) NOT NULL,
    day_of_month   TINYINT      NOT NULL,
    day_of_week    TINYINT      NOT NULL,   -- 1 = Monday
    is_weekend     BIT          NOT NULL,
    CONSTRAINT pk_dim_date PRIMARY KEY CLUSTERED (date_key)
);
GO

CREATE TABLE gold.fact_sales (
    order_number     NVARCHAR(50) NOT NULL,
    product_key      INT          NOT NULL,
    customer_key     INT          NOT NULL,
    order_date_key   INT          NULL,
    ship_date_key    INT          NULL,
    due_date_key     INT          NULL,
    sales_amount     INT,
    quantity         INT,
    price            INT
);
GO
