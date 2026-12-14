-- Daily orders load from the POS landing zone
-- Covers: SET properties, hivevar substitution, dynamic-partition INSERT OVERWRITE,
-- NVL / COALESCE, string + date functions, CASE, regexp_replace, integer division.

SET hive.exec.dynamic.partition = true;
SET hive.exec.dynamic.partition.mode = nonstrict;
SET hive.exec.max.dynamic.partitions = 2000;
SET mapreduce.job.reduces = 32;
SET hivevar:run_date = 2026-12-01;

USE retail_dw;

-- Clean and type the raw POS rows into a staging table
DROP TABLE IF EXISTS retail_dw.stg_pos_clean;
CREATE TABLE retail_dw.stg_pos_clean STORED AS ORC AS
SELECT
    TRIM(txn_id)                                                    AS txn_id,
    UPPER(TRIM(store_code))                                         AS store_code,
    CAST(from_unixtime(unix_timestamp(txn_time, 'dd/MM/yyyy HH:mm:ss')) AS TIMESTAMP) AS txn_ts,
    CAST(regexp_replace(customer_ref, '[^0-9]', '') AS BIGINT)      AS customer_id,
    lower(sku)                                                      AS sku,
    CAST(NVL(qty, '0') AS INT)                                      AS qty,
    CAST(regexp_replace(amount, '[$,]', '') AS DECIMAL(18,2))       AS amount
FROM retail_dw.raw_pos_transactions
WHERE txn_id IS NOT NULL
  AND length(trim(txn_id)) > 0
  AND txn_time RLIKE '^[0-9]{2}/[0-9]{2}/[0-9]{4}';

-- Load orders, one partition per day (dynamic partition column last)
INSERT OVERWRITE TABLE retail_dw.orders PARTITION (order_date)
SELECT
    CAST(conv(substr(md5(s.txn_id), 1, 15), 16, 10) AS BIGINT)     AS order_id,
    s.customer_id,
    s.txn_ts                                                        AS order_ts,
    CASE
        WHEN s.amount < 0 THEN 'REFUND'
        WHEN s.amount = 0 THEN 'VOID'
        ELSE 'COMPLETE'
    END                                                             AS status,
    CASE WHEN s.store_code LIKE 'WEB%' THEN 'online' ELSE 'store' END AS channel,
    'USD'                                                           AS currency,
    SUM(s.amount)                                                   AS gross_amount,
    COALESCE(SUM(IF(s.amount < 0, s.amount, 0)), 0)                 AS discount_amount,
    ROUND(SUM(s.amount) * 0.0825, 2)                                AS tax_amount,
    unix_timestamp(date_add(to_date(s.txn_ts), 2), 'yyyy-MM-dd')    AS shipping_epoch,
    date_format(s.txn_ts, 'yyyy-MM-dd')                             AS order_date
FROM retail_dw.stg_pos_clean s
WHERE to_date(s.txn_ts) BETWEEN date_sub('${hivevar:run_date}', 7) AND '${hivevar:run_date}'
GROUP BY s.txn_id, s.customer_id, s.txn_ts, s.store_code, s.amount;

-- Daily summary for the run date only (static partition)
INSERT OVERWRITE TABLE retail_dw.daily_sales_summary PARTITION (sales_date = '${hivevar:run_date}')
SELECT
    s.store_code,
    NVL(p.category, 'UNKNOWN')                                      AS category,
    COUNT(DISTINCT s.txn_id)                                        AS orders_cnt,
    SUM(s.qty)                                                      AS units_sold,
    SUM(s.amount)                                                   AS net_revenue,
    SUM(s.amount) / COUNT(DISTINCT s.txn_id)                        AS avg_order_value
FROM retail_dw.stg_pos_clean s
LEFT OUTER JOIN retail_dw.products p
    ON s.sku = lower(p.sku)
WHERE to_date(s.txn_ts) = '${hivevar:run_date}'
GROUP BY s.store_code, NVL(p.category, 'UNKNOWN')
HAVING SUM(s.qty) > 0;

-- Customers who ordered in the last 30 days but have no tier yet
SELECT
    c.customer_id,
    concat(c.first_name, ' ', c.last_name)                          AS full_name,
    datediff('${hivevar:run_date}', to_date(c.signup_ts))           AS days_since_signup,
    floor(months_between('${hivevar:run_date}', c.birth_date) / 12) AS age_years,
    year(c.signup_ts)                                               AS signup_year,
    weekofyear(c.signup_ts)                                         AS signup_week
FROM retail_dw.customers c
LEFT SEMI JOIN retail_dw.orders o
    ON c.customer_id = o.customer_id
   AND o.order_date >= date_sub('${hivevar:run_date}', 30)
WHERE c.loyalty_tier IS NULL
  AND c.country = 'US'
LIMIT 1000;
