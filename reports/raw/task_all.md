---
title: "Report"
author: Marat Bogatyrev
date: "06 November 2025 " # LC_TIME=C date +"%d %B %Y"
...

> **ВНИМАНИЕ**.  
> Все тесты выполнялись на тестовом стенде (Docker-окружение). Их можно полностью воспроизвести, воспользовавшись [репозиторием](https://github.com/boosterKRD/pg_performance_tasks/blob/main/README.md).  
> На тестовом стенде все relation были полностью загружены в shared_buffers с помощью pg_prewarm, чтобы исключить влияние I/O и оценивать чисто CPU-bound исполнение. Это позволило использовать время выполнения запросов как ориентир, хотя такой подход не является best practice `(in buffers we trust)`.


# Задание 1 — Анализ расхождений между планом и реальным выполнением запроса

---

## 1. SQL-запрос и описание схемы

**Схема (заимствована из Задания 3, с минимальными правками):**

- **Таблица `experiment_logs_v2` с отлюченным autovacuum:**  

```sql
CREATE TABLE experiment_logs_v2 (
    id            bigserial PRIMARY KEY,
    count_checked integer,
    item_id       integer,
    grp_type      text,
    item_name     text,
    region        text,
    message       text,
    created_at    timestamp without time zone,
    severity      text,
    tags          text[]
) WITH (autovacuum_enabled = false);
```

- **Индекс (под запрос агрегирования):** 
```sql
CREATE INDEX el_gnr_item_idx
  ON experiment_logs_v2 (item_name, grp_type, region, item_id)
  INCLUDE (count_checked)
  WHERE grp_type IS NOT NULL;
```

Тестовая таблица содержит **2 млн строк**.  После вставки выполняется только `ANALYZE`, **без VACUUM**, чтобы страницы не были помечены как *all-visible* в visibility map.

- **Запрос для воспроизведения:**
```sql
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
```

---

## 2. Вывод плана запроса

**До `VACUUM` (VM не all-visible):**
```text
Limit  (cost=182097.65..182097.90 rows=100 width=109) (actual time=1697.274..1697.280 rows=100 loops=1)
  Buffers: shared hit=1611206
  ->  Sort  (cost=182097.65..183646.71 rows=619625 width=109) (actual time=1697.273..1697.276 rows=100 loops=1)
        Sort Key: (sum(count_checked)) DESC
        Sort Method: top-N heapsort  Memory: 46kB
        Buffers: shared hit=1611206
        ->  GroupAggregate  (cost=0.43..158416.02 rows=619625 width=109) (actual time=0.020..1554.563 rows=1599707 loops=1)
              Group Key: item_name, grp_type, region
              Buffers: shared hit=1611203
              ->  Index Only Scan using el_gnr_item_idx on experiment_logs_v2 el  (cost=0.43..132254.66 rows=1597209 width=37) (actual time=0.013..1234.335 rows=1599780 loops=1)
                    Heap Fetches: 1599780
                    Buffers: shared hit=1611203
Settings: effective_cache_size = '3GB', work_mem = '14MB', random_page_cost = '1.1', jit = 'off'
Planning:
  Buffers: shared hit=2
  Memory: used=31kB  allocated=32kB
Planning Time: 0.043 ms
Execution Time: 1697.299 ms
```

**После `VACUUM` (страницы all-visible):**
```text
Limit  (cost=88723.43..88723.68 rows=100 width=109) (actual time=613.218..613.225 rows=100 loops=1)
  Buffers: shared hit=1061571
  ->  Sort  (cost=88723.43..90392.34 rows=667562 width=109) (actual time=613.217..613.220 rows=100 loops=1)
        Sort Key: (sum(count_checked)) DESC
        Sort Method: top-N heapsort  Memory: 46kB
        Buffers: shared hit=1061571
        ->  GroupAggregate  (cost=0.43..63209.69 rows=667562 width=109) (actual time=0.015..470.226 rows=1599707 loops=1)
              Group Key: item_name, grp_type, region
              Buffers: shared hit=1061571
              ->  Index Only Scan using el_gnr_item_idx on experiment_logs_v2 el  (cost=0.43..36583.96 rows=1596009 width=37) (actual time=0.010..157.112 rows=1599780 loops=1)
                    Heap Fetches: 0
                    Buffers: shared hit=1061571
Settings: effective_cache_size = '3GB', work_mem = '14MB', random_page_cost = '1.1', jit = 'off'
Planning:
  Buffers: shared hit=39
  Memory: used=30kB  allocated=64kB
Planning Time: 0.103 ms
Execution Time: 613.249 ms
```

---

## 3. Наблюдения

- Узел плана **одинаковый** в обоих случаях: `Index Only Scan`.
- До `VACUUM` выполняются **heap-чтения** (`Heap Fetches ≈ 1.6 млн`), время выполнения ~1.7 с.
- После `VACUUM` heap-чтений **нет** (`Heap Fetches = 0`), время сокращается до ~0.6 с.
- Разница не связана со статистикой, а вызвана состоянием *visibility map*: пока страницы не all-visible, PostgreSQL вынужден обращаться к heap.
- Следовательно, `Index Only Scan` в плане **не гарантирует**, что данные читаются только из индекса.

# Задание 2 — Оптимизация запроса к таблице `payments`

---

## 1. Описание задачи

Цель — проанализировать и оптимизировать выполнение запроса:

```sql
SELECT narrative, amount, date
FROM payments t
WHERE status = 'PENDING' AND amount = 93087;
```

---

## 2. Структура таблиц и подготовка данных

Для сравнения производительности были созданы три версии таблицы:

| Таблица       | Особенности                                            |
|---------------|--------------------------------------------------------|
| `payments`    | исходная, поле `status` — `text`                       |
| `payments_v2` | поле `status` — `ENUM` + частичный индекс              |
| `payments_v3` | поле `status` — `ENUM` + частичный покрывающий индекс  |

- Тестовая таблица содержит **3 млн строк**.  
- PENDING — это активные, ещё не завершённые платежи, их примерно 1% от общего числа строк.
- Кроме того, около 0.1 % строк имеют amount = 93087, чтобы таких записей было достаточно для выборки, но они по-прежнему оставались редким случаем, имитируя реальные распределения сумм платежей.

> Тип ENUM выбран для колонки status — для небольшой экономии места и строгой типизации, исключающей некорректные значения, которые может прислать приложение.

```sql
CREATE TYPE payment_status AS ENUM ('PENDING','COMPLETED','FAILED','CANCELED');

CREATE INDEX payments_v2_pending_amount_idx -- частичный индекс 
  ON payments_v2 (amount)
  WHERE status = 'PENDING';

CREATE INDEX payments_v3_pending_amount_idx -- частичный покрывающий индекс
  ON payments_v3 (amount)
  INCLUDE (date, narrative)
  WHERE status = 'PENDING';
```

---

## 3. План до оптимизации

```text
 Gather  (cost=1000.00..82244.34 rows=484 width=27) (actual time=0.869..69.739 rows=512 loops=1)
   Workers Planned: 2
   Workers Launched: 2
   Buffers: shared hit=62446
   ->  Parallel Seq Scan on payments  (cost=0.00..81195.94 rows=202 width=27) (actual time=0.292..65.518 rows=171 loops=3)
         Filter: ((status = 'PENDING'::text) AND (amount = 93087))
         Rows Removed by Filter: 999829
         Buffers: shared hit=62446
 Settings: effective_cache_size = '3GB', work_mem = '14MB', random_page_cost = '1.1', jit = 'off'
 Planning:
   Buffers: shared hit=34 read=4 dirtied=2
   Memory: used=12kB  allocated=16kB
 Planning Time: 0.212 ms
 Execution Time: 69.774 ms
```

---

## 4. После частичного индекса (`payments_v2`)

```text
 Index Scan using payments_v2_pending_amount_idx on payments_v2  (cost=0.42..603.84 rows=540 width=27) (actual time=0.009..0.544 rows=512 loops=1)
   Index Cond: (amount = 93087)
   Buffers: shared hit=513
 Settings: effective_cache_size = '3GB', work_mem = '14MB', random_page_cost = '1.1', jit = 'off'
 Planning:
   Buffers: shared hit=33 read=3 dirtied=1
   Memory: used=15kB  allocated=16kB
 Planning Time: 0.265 ms
 Execution Time: 0.561 ms
```

---

## 5. После покрывающего индекса (`payments_v3`)

```text
 Index Only Scan using payments_v3_pending_amount_idx on payments_v3  (cost=0.42..9.89 rows=352 width=27) (actual time=0.068..0.104 rows=512 loops=1)
   Index Cond: (amount = 93087)
   Heap Fetches: 0
   Buffers: shared hit=7 read=2
 Settings: effective_cache_size = '3GB', work_mem = '14MB', random_page_cost = '1.1', jit = 'off'
 Planning:
   Buffers: shared hit=27 read=3 dirtied=2
   Memory: used=16kB  allocated=16kB
 Planning Time: 0.177 ms
 Execution Time: 0.119 ms
```

---

## 6. Сравнение результатов

| Таблица      | Индекс                  | Метод доступа        | Время (мс). | Buffers  |
|---------------|------------------------|----------------------|-------------|----------|
| `payments`    | —                      | Seq Scan             | **69.8**    | 62446    |
| `payments_v2` | partial (`amount`)     | Bitmap Heap Scan     | **0.6**     | 512      |
| `payments_v3` | partial + INCLUDE      | Index Only Scan      | **0.12**    | 9        |


## 7. Вывод и рекомендации
Для ускорения запросов по status='PENDING' и amount рассмотрены два варианта индекса:

 - `CREATE INDEX payments_pending_amount_idx ON payments (amount) WHERE status = 'PENDING';`
    - Использовать, если запросы редкие можем позволить себе прочитать heap или PENDING-данные живут недолго. 
    - Компактный индекс, минимальные накладные расходы, ускоряет выборку в десятки раз.

- `CREATE INDEX payments_pending_amount_inc_idx ON payments (amount) INCLUDE (date, narrative) WHERE status = 'PENDING';`
    - Использовать, если запросы выполняются часто и таблица активно читается.
    Может дать Index Only Scan, но только если VACUUM успел обновить visibility map.
    
    > Если PENDING — новые строки (ещё не проходил vacuum), Index Only Scan не сработает,
    >и выгоды не будет — только дополнительные накладные расходы на обслуживание индекса.

### Итог

В реальной системе платёж со статусом PENDING обычно «живёт» минуты–часы, поэтому VACUUM не успевает сделать страницы all-visible в больших таблицах.
Принудительно запускать autovacuum каждые 10–15 минут имеет смысл лишь в редких случаях это увеличит read amplification и создаст лишнюю нагрузку.

Для таких данных индекс с INCLUDE не даёт преимуществ, а чаще всего только вредит.

---



# Задание 3 — Тюнинг запроса с COALESCE

---

## 1. Описание задачи

Цель — оптимизировать агрегирующий запрос с подзапросом и функцией `COALESCE`, чтобы сократить время выполнения и снизить нагрузку на CPU/I/O.

```sql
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
```

---

## 2. Структура таблиц и подготовка данных

| Таблица              | Особенности                                                      |
|----------------------|------------------------------------------------------------------|
| `experiment_logs`    | исходная, без индексов                                           | 
| `experiment_logs_v2` | добавлен частичный составной индекс с INCLUDE + переписан запрос |

```sql
-- Добавлен индекс и расширеная статистика 
CREATE INDEX el_gnr_item_idx
  ON experiment_logs_v2 (item_name, grp_type, region, item_id)
  INCLUDE (count_checked)
  WHERE grp_type IS NOT NULL;

-- Добавлена расширеная статистика 
CREATE STATISTICS el_gnr_nd (ndistinct) ON item_name, grp_type, region FROM experiment_logs_v2;      
```

- Тестовые таблицы содержит по **2.5 млн строк**.  , 20% строк с grp_type IS NULL.

---

## 3. План до оптимизации

```text
 Limit  (cost=419703.69..419703.94 rows=100 width=112) (actual time=5912.651..5912.658 rows=100 loops=1)
   Buffers: shared hit=108479, temp read=11528 written=11539
   ->  Sort  (cost=419703.69..420328.73 rows=250017 width=112) (actual time=5912.650..5912.653 rows=100 loops=1)
         Sort Key: sub.total_checked DESC
         Sort Method: top-N heapsort  Memory: 37kB
         Buffers: shared hit=108479, temp read=11528 written=11539
         ->  Subquery Scan on sub  (cost=375113.32..410148.22 rows=250017 width=112) (actual time=4150.590..5806.517 rows=1217636 loops=1)
               Buffers: shared hit=108476, temp read=11528 written=11539
               ->  GroupAggregate  (cost=375113.32..407648.05 rows=250017 width=139) (actual time=4150.590..5740.046 rows=1217636 loops=1)
                     Group Key: el.grp_type, el.item_name, el.region
                     Buffers: shared hit=108476, temp read=11528 written=11539
                     ->  Sort  (cost=375113.32..380119.08 rows=2002304 width=35) (actual time=4150.581..5384.763 rows=1999616 loops=1)
                           Sort Key: el.grp_type, el.item_name, el.region, el.item_id
                           Sort Method: external merge  Disk: 92224kB
                           Buffers: shared hit=108476, temp read=11528 written=11539
                           ->  Seq Scan on experiment_logs el  (cost=0.00..133471.72 rows=2002304 width=35) (actual time=0.008..354.417 rows=1999616 loops=1)
                                 Filter: (grp_type IS NOT NULL)
                                 Rows Removed by Filter: 500384
                                 Buffers: shared hit=108470
 Planning:
   Buffers: shared hit=61 read=6 dirtied=3
 Planning Time: 0.335 ms
 Execution Time: 5917.091 ms
```

---

## 4. После оптимизации

Оптимизированный запрос
```sql
SELECT
    el.grp_type                       AS group_type,
    COALESCE(el.item_name, 'Unnamed') AS item_name,
    COALESCE(el.region, 'N/A')        AS region_code,
    SUM(el.count_checked)             AS total_checked,
    COUNT(DISTINCT el.item_id)        AS unique_items
FROM experiment_logs_v2 AS el
WHERE el.grp_type IS NOT NULL
GROUP BY
    el.item_name,
    el.grp_type,
    el.region
ORDER BY
    SUM(el.count_checked) DESC
LIMIT 100;
```

```text
 Limit  (cost=124421.69..124421.94 rows=100 width=107) (actual time=749.399..749.410 rows=100 loops=1)
   Buffers: shared hit=1451564 read=4
   ->  Sort  (cost=124421.69..127207.95 rows=1114501 width=107) (actual time=749.398..749.403 rows=100 loops=1)
         Sort Key: (sum(count_checked)) DESC
         Sort Method: top-N heapsort  Memory: 47kB
         Buffers: shared hit=1451564 read=4
         ->  GroupAggregate  (cost=0.43..81826.27 rows=1114501 width=107) (actual time=0.026..593.615 rows=1217636 loops=1)
               Group Key: item_name, grp_type, region
               Buffers: shared hit=1451564 read=4
               ->  Index Only Scan using el_gnr_item_idx on experiment_logs_v2 el  (cost=0.43..45757.11 rows=1993932 width=35) (actual time=0.019..214.954 rows=1999616 loops=1)
                     Heap Fetches: 0
                     Buffers: shared hit=1451564 read=4
 Settings: effective_cache_size = '3GB', work_mem = '14MB', random_page_cost = '1.1', jit = 'off'
 Planning:
   Buffers: shared hit=21 read=7 dirtied=2
   Memory: used=30kB  allocated=32kB
 Planning Time: 0.486 ms
 Execution Time: 749.436 ms
```

---

## 5. Сравнение результатов

| Вариант  | Индекс          | Метод доступа                    | Время (мс) | Buffers    | Temp (MB) |
|----------|-----------------|----------------------------------|------------|------------|-----------|
| До       | —               | Seq Scan + Sort                  | **5513**   | 108705     | ~78       |
| После    | el_gnr_item_idx | Index Only Scan + GroupAggregate | **735**    | 1454075    | 0         |

> Прирост производительности: **≈7.5× быстрее**, полное исключение временных файлов и heap-доступов.

---

## 6. Изменения и влияние

- Убран внешний подзапрос: планировщик теперь сразу агрегирует по `GROUP BY`, без создания промежуточной CTE/Temp relation.  
- Добавлен частичный составной индекс `el_gnr_item_idx`, который обеспечивает **Index Only Scan** и минимизирует I/O — читается только индекс (он меньше таблицы). Благодаря предсортированности ключей в индексе планировщик выбирает **GroupAggregate** на индексном порядке и избегает полной сортировки всего датасета.
- Исключен не нужный `COALESCE(el.grp_type, 'UNKNOWN')` так как условие предиката уже исключает NULL ->  ` el.grp_type IS NOT NULL`.

---

## 7. Вывод и рекомендации

- Для агрегирующих отчётов по категориям (`item_name`, `region`, `grp_type`) использовать индекс в порядке группировки.  
- Проверять видимость страниц (`VACUUM` и `autovacuum`) — иначе Index Only Scan будет падать в Heap Fetch.  
- Основная причина высокой стоимости запроса — низкая избирательность предиката (el.grp_type IS NOT NULL): на первом этапе в обработку попадает почти весь объём данных, поэтому независимо от выбранного плана "стоимость" запроса остаётся высокой.
- Добавление NDISTINCT для (item_name, grp_type, region) помогло планировщику точнее оценить количество групп (~1.1M вместо ~200k). На сам план это не повлияло, но снижает риск, что он выберет неудачную стратегию, например хеш-агрегацию. Использовать стоит только тогда, когда реально видите ошибки в оценках и выборе неудачного плана (last line of defense).
- Добавление индекса вызывает неизбежное **замедление операций записи**: нужно обновлять сам индекс, а также теряется возможность **HOT-update**, если изменяются его колонки.  

---


