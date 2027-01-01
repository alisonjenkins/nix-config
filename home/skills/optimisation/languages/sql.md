# SQL: PostgreSQL and SQLite

Look at how many queries run before you look at how fast one is. A hundred
fast queries in a loop is the usual cause of a slow page.

## Profiling

| Question | PostgreSQL | SQLite |
|---|---|---|
| Which queries cost most in total | `pg_stat_statements`, ordered by `total_exec_time` | Log and time them in the app |
| Why this one is slow | `EXPLAIN (ANALYZE, BUFFERS) ...` | `EXPLAIN QUERY PLAN ...`, `.scanstats on` in the shell |
| What is waiting now | `pg_stat_activity`: `wait_event_type`, `wait_event` | Look for `SQLITE_BUSY` |
| Slow ones as they happen | `auto_explain`; its timing option costs something | none |

`EXPLAIN ANALYZE` **runs the statement**. For a write, wrap it in `BEGIN` and
`ROLLBACK`, and not on production. Triggers and sequences still run.

Use data of production size and shape. The planner picks another plan for a
small table.

## Reading a PostgreSQL plan

- **Estimated rows far from actual rows** is the first thing to look for. Run
  `ANALYZE`; for columns that depend on each other, use `CREATE STATISTICS`.
- **`loops=`**: times and rows are per loop, so multiply.
- **`Rows Removed by Filter` is high**: an index is missing or does not fit.
- **`Sort Method: external merge Disk`**: the sort did not fit in `work_mem`.
- **`Heap Fetches` is high on an index-only scan**: the table needs a vacuum.
- **Many `shared read` buffers**: it came from outside the buffer cache. Run
  it twice and report cold and warm apart.
- A sequential scan is right when the query needs much of the table.

## What to change

1. **N+1 queries.** One join, or one `WHERE id = ANY($1)`.
2. **Ask for less.** Only the columns you use, filtered in the database.
3. **The index.** Equality columns first, then the range or sort column. An
   expression such as `lower(email)` needs an index on that expression. A
   partial index suits a filter that is always the same; `INCLUDE` allows an
   index-only scan. Each index slows every write, so drop unused ones.
4. **Paging.** `WHERE (created, id) < ($1, $2) ORDER BY created DESC, id DESC
   LIMIT 50`. `OFFSET 100000` reads and throws away 100,000 rows.
5. **Batch the writes.** One transaction, many rows per `INSERT`, or `COPY`
   in PostgreSQL. In SQLite one transaction per row is the usual cause of
   slow inserts.
6. **Short transactions.** Never hold one open across a network call.
7. **Prepared statements**, and a connection pool.

## PostgreSQL settings

| Setting | Use |
|---|---|
| `work_mem` | Per sort or hash, **per query**, so it multiplies. Raise it for one session |
| `random_page_cost` | The default of 4 suits spinning disks. Use about 1.1 on SSD |
| `plan_cache_mode` | A prepared statement may switch to a generic plan after five runs. If the sixth is slow, try `force_custom_plan` |
| `fillfactor` below 100 | Room for in-place updates on a table with many updates |
| Version 18 | `EXPLAIN ANALYZE` shows buffers by default, and a multi-column index can be used without its first column in some cases |

Build an index on a live table with `CREATE INDEX CONCURRENTLY`. It cannot
run inside a transaction, and a failed one leaves an invalid index to drop.

## SQLite settings

- `PRAGMA journal_mode=WAL` lets readers work during a write. There is still
  only one writer. Do not use it on a network file system.
- `PRAGMA synchronous=NORMAL` with WAL is much faster for small commits. A
  power cut can lose the last commits, though it does not corrupt the file.
  That is the user's choice.
- `PRAGMA busy_timeout` stops needless `SQLITE_BUSY` errors.
- `PRAGMA optimize=0x10002` when a long-lived connection opens, then `PRAGMA
  optimize` about once a day.
- `WITHOUT ROWID` suits small rows with a text or composite primary key.
