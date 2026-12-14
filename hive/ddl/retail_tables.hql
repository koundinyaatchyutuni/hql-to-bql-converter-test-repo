-- Retail warehouse DDL
-- Covers: partitioned + bucketed tables, ORC/Parquet/Text storage, complex types,
-- external tables with SerDe, TBLPROPERTIES, COMMENTs.

CREATE DATABASE IF NOT EXISTS retail_dw COMMENT 'Retail data warehouse';
USE retail_dw;

CREATE TABLE IF NOT EXISTS retail_dw.customers (
    customer_id      BIGINT        COMMENT 'Surrogate customer key',
    first_name       STRING,
    last_name        STRING,
    email            VARCHAR(255),
    phone            CHAR(15),
    birth_date       DATE,
    signup_ts        TIMESTAMP,
    loyalty_tier     TINYINT,
    lifetime_value   DECIMAL(18,2),
    is_active        BOOLEAN,
    preferences      MAP<STRING, STRING>,
    addresses        ARRAY<STRUCT<type:STRING, line1:STRING, city:STRING, zip:STRING>>
)
COMMENT 'Customer master'
PARTITIONED BY (country STRING)
CLUSTERED BY (customer_id) SORTED BY (customer_id ASC) INTO 32 BUCKETS
STORED AS ORC
TBLPROPERTIES ('orc.compress' = 'SNAPPY', 'transactional' = 'false');

CREATE TABLE IF NOT EXISTS retail_dw.products (
    product_id       INT,
    sku              STRING,
    product_name     STRING,
    category         STRING,
    sub_category     STRING,
    unit_price       DOUBLE,
    unit_cost        FLOAT,
    tags             ARRAY<STRING>,
    attributes       MAP<STRING, STRING>,
    launched_on      DATE
)
STORED AS PARQUET;

CREATE TABLE IF NOT EXISTS retail_dw.orders (
    order_id         BIGINT,
    customer_id      BIGINT,
    order_ts         TIMESTAMP,
    status           STRING,
    channel          STRING,
    currency         STRING,
    gross_amount     DECIMAL(18,2),
    discount_amount  DECIMAL(18,2),
    tax_amount       DECIMAL(18,2),
    shipping_epoch   BIGINT        COMMENT 'Unix seconds when shipped'
)
PARTITIONED BY (order_date STRING)
STORED AS ORC;

CREATE TABLE IF NOT EXISTS retail_dw.order_items (
    order_id         BIGINT,
    line_no          SMALLINT,
    product_id       INT,
    quantity         INT,
    unit_price       DECIMAL(12,2),
    line_discount    DECIMAL(12,2)
)
PARTITIONED BY (order_date STRING)
STORED AS ORC;

-- Raw landing zone: CSV files dropped by the POS system
CREATE EXTERNAL TABLE IF NOT EXISTS retail_dw.raw_pos_transactions (
    txn_id           STRING,
    store_code       STRING,
    txn_time         STRING,
    customer_ref     STRING,
    sku              STRING,
    qty              STRING,
    amount           STRING
)
ROW FORMAT DELIMITED
    FIELDS TERMINATED BY ','
    LINES TERMINATED BY '\n'
STORED AS TEXTFILE
LOCATION 'hdfs:///landing/pos/transactions'
TBLPROPERTIES ('skip.header.line.count' = '1');

-- Raw clickstream as JSON lines
CREATE EXTERNAL TABLE IF NOT EXISTS retail_dw.raw_web_events (
    event_json       STRING
)
PARTITIONED BY (dt STRING, hr STRING)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.lazy.LazySimpleSerDe'
STORED AS TEXTFILE
LOCATION 's3a://retail-landing/web_events/';

CREATE TABLE IF NOT EXISTS retail_dw.daily_sales_summary (
    store_code       STRING,
    category         STRING,
    orders_cnt       BIGINT,
    units_sold       BIGINT,
    net_revenue      DECIMAL(20,2),
    avg_order_value  DOUBLE
)
PARTITIONED BY (sales_date STRING)
STORED AS ORC;
