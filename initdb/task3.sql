
CREATE EXTENSION IF NOT EXISTS pg_prewarm;
CREATE EXTENSION IF NOT EXISTS  pg_buffercache;

DROP TABLE IF EXISTS experiment_logs;
DROP TABLE IF EXISTS experiment_logs_v2;

CREATE TABLE experiment_logs (
    id              bigserial PRIMARY KEY,
    count_checked   integer,
    item_id         integer,
    grp_type        text,
    item_name       text,
    region          text,
    --тут для увеличения размера строки добавленны допю столбецы
    message         text,
    created_at      timestamp without time zone,
    severity        text,
    tags            text[]
);

INSERT INTO experiment_logs (
    count_checked, item_id, grp_type, item_name, region,
    message, created_at, severity, tags
)
SELECT
    (1 + (random() * 998)::int) AS count_checked,                -- 1–999
    (1 + (random() * 199)::int) AS item_id,                      -- 1–200
    CASE WHEN random() < 0.2
         THEN NULL
         ELSE 'group_' || (1 + (random() * 4)::int)
    END AS grp_type,                                             -- 4 групп и 20% строк с NULL
    'item_'   || (1 + (random() * 19999)::int) AS item_name,    -- 20k item_name
    'region_' || (1 + (random() * 19)::int) AS region,           -- 20 регионов
    repeat(chr(65 + (random() * 25)::int), 200) AS message,      -- 200-символьный текст
    (now() - (random() * interval '2 years')) AS created_at,
    (ARRAY['INFO','WARN','ERROR'])[(1 + (random()*2)::int)+1] AS severity,
    ARRAY[
      'tag_' || (1 + (random()*20)::int),
      'tag_' || (1 + (random()*20)::int)
    ]::text[] AS tags
FROM generate_series(1, COALESCE(current_setting('maratos.scale', true), '2000000')::int);

CREATE TABLE experiment_logs_v2 AS SELECT * FROM experiment_logs;

CREATE STATISTICS el_gnr_nd (ndistinct) ON item_name, grp_type, region FROM experiment_logs_v2;

DROP INDEX IF EXISTS el_gnr_item_idx;
CREATE INDEX el_gnr_item_idx ON experiment_logs_v2 (item_name, grp_type, region, item_id) INCLUDE (count_checked) WHERE grp_type IS NOT NULL;

VACUUM experiment_logs;
VACUUM experiment_logs_v2;
ANALYZE experiment_logs;
ANALYZE experiment_logs_v2;
