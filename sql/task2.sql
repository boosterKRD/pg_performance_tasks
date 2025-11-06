\o /dev/null
-- \echo '=== Prewarm table and index into shared buffers ==='
SELECT pg_prewarm('payments', mode := 'buffer');
SELECT pg_prewarm('payments_v2', mode := 'buffer');
SELECT pg_prewarm('payments_v2_pending_amount_idx', mode := 'buffer');
SELECT pg_prewarm('payments_v3_pending_amount_idx', mode := 'buffer');

SELECT  
    c.relname, pg_size_pretty(count(*) * 8192) AS buffered, 
    round(100.0 * count(*) / (SELECT setting FROM pg_settings WHERE name='shared_buffers')::integer,1) AS buffers_percent,
    round(100.0 * count(*) * 8192 / pg_relation_size(c.oid),1) AS percent_of_relation
FROM pg_class c
INNER JOIN pg_buffercache b ON b.relfilenode = c.relfilenode
INNER JOIN pg_database d ON (b.reldatabase = d.oid AND d.datname = current_database())
INNER JOIN  pg_namespace n ON c.relnamespace = n.oid
WHERE 
    c.relname IN ('payments', 'payments_v2', 'payments_v3', 'payments_v2_pending_amount_idx', 'payments_v3_pending_amount_idx') and
    n.nspname NOT IN ('pg_catalog', 'information_schema') 
GROUP BY c.oid, c.relname
ORDER BY 3 DESC;
\o
----

\echo '=== Starting EXPLAIN ANALYZE for 1 ==='

EXPLAIN (ANALYZE, BUFFERS, SUMMARY, SETTINGS, MEMORY)
SELECT narrative, amount, date
FROM payments
WHERE status = 'PENDING'
  AND amount = 93087;


\echo '=== Starting EXPLAIN ANALYZE for 2 ==='

EXPLAIN (ANALYZE, BUFFERS, SUMMARY, SETTINGS, MEMORY)
SELECT narrative, amount, date
FROM payments_v2
WHERE status = 'PENDING'
  AND amount = 93087;



\echo '=== Starting EXPLAIN ANALYZE for 3 ==='

EXPLAIN (ANALYZE, BUFFERS, SUMMARY, SETTINGS, MEMORY)
SELECT narrative, amount, date
FROM payments_v3
WHERE status = 'PENDING'
  AND amount = 93087;

