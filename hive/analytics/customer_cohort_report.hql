-- Customer cohort and ranking report
-- Covers: CTEs, window functions (ROW_NUMBER, LAG, LEAD, NTILE, running sums),
-- percentile_approx, GROUPING SETS / WITH ROLLUP, GROUPING__ID,
-- DISTRIBUTE BY / SORT BY, CLUSTER BY, trunc / date arithmetic.

SET hive.groupby.orderby.position.alias = true;

USE retail_dw;

WITH first_orders AS (
    SELECT
        customer_id,
        MIN(to_date(order_ts))                                      AS first_order_date
    FROM retail_dw.orders
    WHERE status = 'COMPLETE'
    GROUP BY customer_id
),
monthly AS (
    SELECT
        o.customer_id,
        trunc(to_date(o.order_ts), 'MM')                            AS order_month,
        SUM(o.gross_amount - o.discount_amount)                     AS net_amount,
        COUNT(*)                                                    AS orders_cnt
    FROM retail_dw.orders o
    WHERE o.order_date >= '2026-01-01'
    GROUP BY o.customer_id, trunc(to_date(o.order_ts), 'MM')
)
SELECT
    date_format(f.first_order_date, 'yyyy-MM')                      AS cohort_month,
    CAST(months_between(m.order_month, trunc(f.first_order_date, 'MM')) AS INT) AS month_offset,
    COUNT(DISTINCT m.customer_id)                                   AS active_customers,
    SUM(m.net_amount)                                               AS cohort_revenue,
    percentile_approx(m.net_amount, 0.5)                            AS median_spend,
    percentile_approx(m.net_amount, array(0.25, 0.75, 0.95))        AS spend_quartiles
FROM monthly m
JOIN first_orders f
    ON m.customer_id = f.customer_id
GROUP BY
    date_format(f.first_order_date, 'yyyy-MM'),
    CAST(months_between(m.order_month, trunc(f.first_order_date, 'MM')) AS INT)
ORDER BY cohort_month, month_offset;

-- Per-customer order history with gaps and running totals
SELECT
    customer_id,
    order_id,
    order_ts,
    gross_amount,
    ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY order_ts)                       AS order_seq,
    LAG(order_ts, 1) OVER (PARTITION BY customer_id ORDER BY order_ts)                    AS prev_order_ts,
    datediff(to_date(order_ts),
             to_date(LAG(order_ts, 1) OVER (PARTITION BY customer_id ORDER BY order_ts))) AS days_since_prev,
    LEAD(gross_amount) OVER (PARTITION BY customer_id ORDER BY order_ts)                  AS next_amount,
    SUM(gross_amount) OVER (PARTITION BY customer_id ORDER BY order_ts
                            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)             AS running_spend,
    AVG(gross_amount) OVER (PARTITION BY customer_id ORDER BY order_ts
                            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)                     AS moving_avg_3
FROM retail_dw.orders
WHERE order_date BETWEEN '2026-10-01' AND '2026-12-31'
DISTRIBUTE BY customer_id
SORT BY customer_id, order_ts;

-- Spend deciles and top-3 customers per country
SELECT *
FROM (
    SELECT
        c.country,
        c.customer_id,
        c.lifetime_value,
        NTILE(10) OVER (PARTITION BY c.country ORDER BY c.lifetime_value DESC)      AS spend_decile,
        DENSE_RANK() OVER (PARTITION BY c.country ORDER BY c.lifetime_value DESC)   AS country_rank,
        c.lifetime_value / SUM(c.lifetime_value) OVER (PARTITION BY c.country)      AS share_of_country
    FROM retail_dw.customers c
    WHERE c.is_active = true
) ranked
WHERE country_rank <= 3;

-- Multi-level revenue rollup
SELECT
    channel,
    status,
    substr(order_date, 1, 7)                                        AS order_month,
    GROUPING__ID                                                    AS grouping_level,
    COUNT(*)                                                        AS orders_cnt,
    SUM(gross_amount)                                               AS revenue
FROM retail_dw.orders
WHERE order_date >= '2026-01-01'
GROUP BY channel, status, substr(order_date, 1, 7)
GROUPING SETS (
    (channel, status, substr(order_date, 1, 7)),
    (channel, substr(order_date, 1, 7)),
    (channel),
    ()
);

SELECT
    category,
    sub_category,
    COUNT(*)            AS product_cnt,
    AVG(unit_price)     AS avg_price
FROM retail_dw.products
GROUP BY category, sub_category WITH ROLLUP;

-- Export-friendly ordering for downstream reducers
SELECT customer_id, email, country
FROM retail_dw.customers
WHERE email RLIKE '^[^@]+@[^@]+\\.[a-z]{2,}$'
CLUSTER BY customer_id;
