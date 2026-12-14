-- Legacy inventory snapshot job
-- Intentionally uses Hive features with no direct BigQuery equivalent, to check
-- that the converter flags them with TODO(REVIEW) comments instead of dropping them.
-- Covers: ADD JAR, CREATE TEMPORARY FUNCTION (UDF), TRANSFORM ... USING script,
-- MSCK REPAIR, ANALYZE TABLE, INSERT INTO with VALUES, TABLESAMPLE, UNION ALL,
-- DROP PARTITION, CREATE VIEW, sort-merge bucket hints.

ADD JAR hdfs:///libs/retail-udfs-1.4.jar;
ADD FILE hdfs:///scripts/normalize_location.py;
CREATE TEMPORARY FUNCTION normalize_sku AS 'com.retail.hive.udf.NormalizeSku';

SET hive.auto.convert.join = true;
SET hive.optimize.bucketmapjoin = true;

USE retail_dw;

CREATE TABLE IF NOT EXISTS retail_dw.inventory_snapshot (
    warehouse_id   STRING,
    sku            STRING,
    on_hand        INT,
    reserved       INT,
    available      INT,
    location_code  STRING,
    snapshot_ts    TIMESTAMP
)
PARTITIONED BY (snapshot_date STRING)
CLUSTERED BY (sku) INTO 16 BUCKETS
STORED AS ORC;

CREATE EXTERNAL TABLE IF NOT EXISTS retail_dw.raw_inventory (
    line STRING
)
PARTITIONED BY (load_date STRING)
STORED AS TEXTFILE
LOCATION 'hdfs:///landing/inventory/';

MSCK REPAIR TABLE retail_dw.raw_inventory;

-- Parse fixed-width lines with an external Python script
INSERT OVERWRITE TABLE retail_dw.inventory_snapshot PARTITION (snapshot_date = '2026-12-01')
SELECT
    warehouse_id,
    normalize_sku(sku)                       AS sku,
    CAST(on_hand AS INT),
    CAST(reserved AS INT),
    CAST(on_hand AS INT) - CAST(reserved AS INT) AS available,
    location_code,
    current_timestamp()                      AS snapshot_ts
FROM (
    SELECT TRANSFORM (line)
        USING 'python normalize_location.py'
        AS (warehouse_id STRING, sku STRING, on_hand STRING, reserved STRING, location_code STRING)
    FROM retail_dw.raw_inventory
    WHERE load_date = '2026-12-01'
) parsed
WHERE warehouse_id IS NOT NULL;

-- Manual corrections appended by ops
INSERT INTO TABLE retail_dw.inventory_snapshot PARTITION (snapshot_date = '2026-12-01')
VALUES
    ('WH01', 'sku-1001', 40, 5, 35, 'A-01-03', '2026-12-01 06:00:00'),
    ('WH02', 'sku-2044', 12, 0, 12, 'B-11-01', '2026-12-01 06:00:00');

ANALYZE TABLE retail_dw.inventory_snapshot PARTITION (snapshot_date = '2026-12-01') COMPUTE STATISTICS;
ANALYZE TABLE retail_dw.inventory_snapshot PARTITION (snapshot_date = '2026-12-01') COMPUTE STATISTICS FOR COLUMNS;

-- Keep 90 days of snapshots
ALTER TABLE retail_dw.inventory_snapshot DROP IF EXISTS PARTITION (snapshot_date < '2026-09-02');

-- Quick QA on a 1% bucket sample
SELECT warehouse_id, COUNT(*) AS sampled_rows, SUM(available) AS sampled_available
FROM retail_dw.inventory_snapshot TABLESAMPLE (BUCKET 1 OUT OF 16 ON sku) s
WHERE snapshot_date = '2026-12-01'
GROUP BY warehouse_id;

-- Map-join hint against the small products dimension
SELECT /*+ MAPJOIN(p) */
    i.warehouse_id,
    p.category,
    SUM(i.available)                         AS available_units,
    SUM(i.available * p.unit_cost)           AS inventory_cost
FROM retail_dw.inventory_snapshot i
JOIN retail_dw.products p
    ON i.sku = lower(p.sku)
WHERE i.snapshot_date = '2026-12-01'
GROUP BY i.warehouse_id, p.category;

CREATE OR REPLACE VIEW retail_dw.v_low_stock AS
SELECT warehouse_id, sku, available
FROM retail_dw.inventory_snapshot
WHERE snapshot_date = '2026-12-01' AND available < 10
UNION ALL
SELECT 'ALL' AS warehouse_id, sku, SUM(available) AS available
FROM retail_dw.inventory_snapshot
WHERE snapshot_date = '2026-12-01'
GROUP BY sku
HAVING SUM(available) < 25;
