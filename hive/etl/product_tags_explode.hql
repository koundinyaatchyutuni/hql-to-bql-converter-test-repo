-- Product tag and attribute flattening
-- Covers: LATERAL VIEW explode / posexplode / OUTER, map access, map_keys,
-- split, size, array_contains, collect_list / collect_set, concat_ws, sort_array.

USE retail_dw;

CREATE TABLE IF NOT EXISTS retail_dw.product_tag_bridge (
    product_id   INT,
    tag_pos      INT,
    tag          STRING
)
STORED AS ORC;

-- One row per product tag, keeping the tag position
INSERT OVERWRITE TABLE retail_dw.product_tag_bridge
SELECT
    p.product_id,
    t.pos           AS tag_pos,
    lower(trim(t.tag)) AS tag
FROM retail_dw.products p
LATERAL VIEW posexplode(p.tags) t AS pos, tag
WHERE size(p.tags) > 0;

-- Attribute map flattened to key/value rows; keep products without attributes
SELECT
    p.product_id,
    p.product_name,
    attr.attr_key,
    attr.attr_value
FROM retail_dw.products p
LATERAL VIEW OUTER explode(p.attributes) attr AS attr_key, attr_value;

-- Map lookups and array helpers
SELECT
    product_id,
    attributes['color']                         AS color,
    attributes['size']                          AS size_label,
    map_keys(attributes)                        AS attribute_names,
    size(map_keys(attributes))                  AS attribute_count,
    array_contains(tags, 'clearance')           AS is_clearance,
    tags[0]                                     AS primary_tag,
    split(sku, '-')[1]                          AS sku_family,
    sort_array(tags)                            AS tags_sorted
FROM retail_dw.products
WHERE category IN ('Apparel', 'Footwear');

-- Comma-separated string column exploded inline
SELECT
    store_code,
    item
FROM (
    SELECT 'S001' AS store_code, 'milk,bread,eggs' AS basket
    UNION ALL
    SELECT 'S002', 'coffee,,tea'
) baskets
LATERAL VIEW explode(split(basket, ',')) b AS item
WHERE item <> '';

-- Re-aggregate tags per category
SELECT
    p.category,
    collect_set(b.tag)                          AS distinct_tags,
    concat_ws('|', collect_list(b.tag))         AS all_tags_pipe,
    count(DISTINCT b.tag)                       AS tag_count
FROM retail_dw.product_tag_bridge b
JOIN retail_dw.products p
    ON b.product_id = p.product_id
GROUP BY p.category
ORDER BY tag_count DESC;

-- Customer addresses (array of structs) flattened
SELECT
    c.customer_id,
    a.addr.type                                 AS address_type,
    a.addr.city                                 AS city,
    a.addr.zip                                  AS zip
FROM retail_dw.customers c
LATERAL VIEW explode(c.addresses) a AS addr
WHERE c.country = 'US'
  AND a.addr.type = 'shipping';
