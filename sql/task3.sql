\o /dev/null
-- \echo '=== Prewarm table and index into shared buffers ==='
SELECT pg_prewarm('experiment_logs', mode := 'buffer');
SELECT pg_prewarm('el_gnr_item_idx', mode := 'buffer');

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

----

\echo '=== Starting EXPLAIN ANALYZE for COALESCE query (Original query) ==='

explain (ANALYZE, BUFFERS, SUMMARY)
SELECT sub.grp AS group_type,
       sub.name AS item_name,
       sub.region AS region_code,
       sub.total_checked,
       sub.unique_items
FROM (
    SELECT COALESCE(el.grp_type, 'UNKNOWN') AS grp,
           COALESCE(el.item_name, 'Unnamed') AS name,
           COALESCE(el.region, 'N/A') AS region,
           SUM(el.count_checked) AS total_checked,
           COUNT(DISTINCT el.item_id) AS unique_items
    FROM experiment_logs el
    WHERE el.grp_type IS NOT NULL
    GROUP BY el.grp_type, el.item_name, el.region
) AS sub
ORDER BY sub.total_checked DESC
LIMIT 100;


---
\echo '=== Starting EXPLAIN ANALYZE for Optimized query ==='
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

SELECT relname, relpages FROM pg_class
WHERE relname IN ('experiment_logs_v2', 'el_gnr_item_idx');