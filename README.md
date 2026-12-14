# Sample Hive SQL repo

Test inputs for the HiveQL → BigQuery converter's `--github` mode.

| File | What it exercises |
|---|---|
| `hive/ddl/retail_tables.hql` | DDL: partitions, buckets, ORC/Parquet/Text, ARRAY/MAP/STRUCT, external tables, SerDe |
| `hive/etl/daily_orders_load.hql` | SET/hivevar, dynamic-partition INSERT OVERWRITE, NVL, date and string functions, LEFT SEMI JOIN |
| `hive/etl/product_tags_explode.hql` | LATERAL VIEW explode/posexplode/OUTER, map and array functions, collect_set/collect_list |
| `hive/analytics/customer_cohort_report.hql` | CTEs, window functions, percentile_approx, GROUPING SETS, WITH ROLLUP, DISTRIBUTE/SORT/CLUSTER BY |
| `hive/analytics/web_events_json.hql` | get_json_object, json_tuple, parse_url, regexp_extract, multi-insert |
| `hive/legacy/inventory_snapshot_legacy.hql` | Features with no direct BigQuery equivalent: ADD JAR, UDFs, TRANSFORM, MSCK, ANALYZE, TABLESAMPLE, MAPJOIN hint |
| `scripts/notes.sql` | Not `.hql`, so the default `*.hql` pattern should skip it |
