-- Web clickstream parsing from raw JSON
-- Covers: get_json_object, json_tuple via LATERAL VIEW, parse_url, regexp_extract,
-- from_unixtime with formats, multi-insert (FROM ... INSERT ... INSERT ...),
-- static + dynamic partitions, MSCK-free ADD PARTITION.

SET hive.exec.dynamic.partition.mode = nonstrict;
SET hive.vectorized.execution.enabled = true;

USE retail_dw;

ALTER TABLE retail_dw.raw_web_events ADD IF NOT EXISTS
    PARTITION (dt = '2026-12-01', hr = '00')
    LOCATION 's3a://retail-landing/web_events/dt=2026-12-01/hr=00/';

CREATE TABLE IF NOT EXISTS retail_dw.web_page_views (
    session_id     STRING,
    user_id        BIGINT,
    event_ts       TIMESTAMP,
    page_host      STRING,
    page_path      STRING,
    utm_source     STRING,
    utm_campaign   STRING,
    device         STRING,
    product_id     INT
)
PARTITIONED BY (event_date STRING)
STORED AS ORC;

CREATE TABLE IF NOT EXISTS retail_dw.web_add_to_cart (
    session_id     STRING,
    user_id        BIGINT,
    event_ts       TIMESTAMP,
    product_id     INT,
    quantity       INT,
    price          DOUBLE
)
PARTITIONED BY (event_date STRING)
STORED AS ORC;

CREATE TABLE IF NOT EXISTS retail_dw.web_bad_events (
    raw_json       STRING,
    reason         STRING
)
PARTITIONED BY (event_date STRING)
STORED AS TEXTFILE;

-- Single scan of the raw data feeding three targets
FROM (
    SELECT
        r.event_json,
        j.event_type,
        j.session_id,
        CAST(j.user_id AS BIGINT)                                           AS user_id,
        CAST(from_unixtime(CAST(j.ts_ms AS BIGINT) DIV 1000, 'yyyy-MM-dd HH:mm:ss') AS TIMESTAMP) AS event_ts,
        j.url,
        get_json_object(r.event_json, '$.device.type')                      AS device,
        get_json_object(r.event_json, '$.cart.items[0].product_id')         AS cart_product_id,
        get_json_object(r.event_json, '$.cart.items[0].qty')                AS cart_qty,
        get_json_object(r.event_json, '$.cart.items[0].price')              AS cart_price,
        r.dt
    FROM retail_dw.raw_web_events r
    LATERAL VIEW json_tuple(r.event_json, 'event_type', 'session_id', 'user_id', 'ts_ms', 'url') j
        AS event_type, session_id, user_id, ts_ms, url
    WHERE r.dt = '2026-12-01'
) e
INSERT OVERWRITE TABLE retail_dw.web_page_views PARTITION (event_date)
SELECT
    e.session_id,
    e.user_id,
    e.event_ts,
    parse_url(e.url, 'HOST')                                                AS page_host,
    parse_url(e.url, 'PATH')                                                AS page_path,
    parse_url(e.url, 'QUERY', 'utm_source')                                 AS utm_source,
    parse_url(e.url, 'QUERY', 'utm_campaign')                               AS utm_campaign,
    NVL(e.device, 'unknown')                                                AS device,
    CAST(regexp_extract(parse_url(e.url, 'PATH'), '/product/([0-9]+)', 1) AS INT) AS product_id,
    e.dt                                                                    AS event_date
WHERE e.event_type = 'page_view'
INSERT OVERWRITE TABLE retail_dw.web_add_to_cart PARTITION (event_date)
SELECT
    e.session_id,
    e.user_id,
    e.event_ts,
    CAST(e.cart_product_id AS INT),
    CAST(e.cart_qty AS INT),
    CAST(e.cart_price AS DOUBLE),
    e.dt
WHERE e.event_type = 'add_to_cart'
INSERT OVERWRITE TABLE retail_dw.web_bad_events PARTITION (event_date = '2026-12-01')
SELECT
    e.event_json,
    CASE
        WHEN e.session_id IS NULL THEN 'missing_session'
        WHEN e.event_ts IS NULL  THEN 'bad_timestamp'
        ELSE 'unknown_event_type'
    END
WHERE e.session_id IS NULL
   OR e.event_ts IS NULL
   OR e.event_type NOT IN ('page_view', 'add_to_cart', 'purchase');

-- Session funnel for the day
SELECT
    pv.session_id,
    MIN(pv.event_ts)                                                        AS session_start,
    MAX(pv.event_ts)                                                        AS session_end,
    (unix_timestamp(MAX(pv.event_ts)) - unix_timestamp(MIN(pv.event_ts))) / 60 AS session_minutes,
    COUNT(DISTINCT pv.page_path)                                            AS pages_viewed,
    MAX(IF(c.session_id IS NOT NULL, 1, 0))                                 AS added_to_cart
FROM retail_dw.web_page_views pv
LEFT JOIN retail_dw.web_add_to_cart c
    ON pv.session_id = c.session_id
   AND c.event_date = '2026-12-01'
WHERE pv.event_date = '2026-12-01'
GROUP BY pv.session_id
HAVING COUNT(*) > 1;
