
\o /dev/null
-- \echo '=== PREWARM: loading tables and indexes into shared_buffers (pg_prewarm ==='
SELECT pg_prewarm('experiment_logs_v2', mode := 'buffer');
SELECT pg_prewarm('el_gnr_item_idx', mode := 'buffer');

-- \echo '=== Checking: relation share in buffers === '
SELECT  
    c.relname, pg_size_pretty(count(*) * 8192) AS buffered, 
    round(100.0 * count(*) / (SELECT setting FROM pg_settings WHERE name='shared_buffers')::integer,1) AS buffers_percent,
    round(100.0 * count(*) * 8192 / pg_relation_size(c.oid),1) AS percent_of_relation
FROM pg_class c
INNER JOIN pg_buffercache b ON b.relfilenode = c.relfilenode
INNER JOIN pg_database d ON (b.reldatabase = d.oid AND d.datname = current_database())
INNER JOIN  pg_namespace n ON c.relnamespace = n.oid
WHERE 
    c.relname IN ('experiment_logs', 'experiment_logs_v2', 'el_gnr_item_idx') and
    n.nspname NOT IN ('pg_catalog', 'information_schema') 
GROUP BY c.oid, c.relname
ORDER BY 3 DESC;
\o
---
\echo '=== Starting EXPLAIN (plan only) ==='
EXPLAIN
SELECT
  el.grp_type AS group_type,
  COALESCE(el.item_name, 'Unnamed') AS item_name,
  COALESCE(el.region, 'N/A') AS region_code,
  SUM(el.count_checked) AS total_checked,
  COUNT(DISTINCT el.item_id) AS unique_items
FROM experiment_logs_v2 el
WHERE el.grp_type IS NOT NULL
GROUP BY el.item_name, el.grp_type, el.region
ORDER BY SUM(el.count_checked) DESC
LIMIT 100;

\echo '=== Running EXPLAIN ANALYZE before vacuuming ==='
EXPLAIN (ANALYZE, BUFFERS, SUMMARY, SETTINGS, MEMORY)
SELECT
  el.grp_type AS group_type,
  COALESCE(el.item_name, 'Unnamed') AS item_name,
  COALESCE(el.region, 'N/A') AS region_code,
  SUM(el.count_checked) AS total_checked,
  COUNT(DISTINCT el.item_id) AS unique_items
FROM experiment_logs_v2 el
WHERE el.grp_type IS NOT NULL
GROUP BY el.item_name, el.grp_type, el.region
ORDER BY SUM(el.count_checked) DESC
LIMIT 100;

\echo '=== VACUUM (ANALYZE) experiment_logs_v2 ==='
VACUUM (ANALYZE) experiment_logs_v2;

\echo '=== Running EXPLAIN ANALYZE after vacuuming ==='
EXPLAIN (ANALYZE, BUFFERS, SUMMARY, SETTINGS, MEMORY)
SELECT
  el.grp_type AS group_type,
  COALESCE(el.item_name, 'Unnamed') AS item_name,
  COALESCE(el.region, 'N/A') AS region_code,
  SUM(el.count_checked) AS total_checked,
  COUNT(DISTINCT el.item_id) AS unique_items
FROM experiment_logs_v2 el
WHERE el.grp_type IS NOT NULL
GROUP BY el.item_name, el.grp_type, el.region
ORDER BY SUM(el.count_checked) DESC
LIMIT 100;

