# Step 4 — Historical Top CPU Consumers (Plan Cache, Cumulative)

Execute via the SQL query tool. Aggregates **cumulative** CPU since each plan was compiled.
`last_execution_time` filters to recently-active plans, but `total_worker_time` covers all
executions since the plan entered cache — not just the lookback window.

```sql
-- total_worker_time is cumulative since plan compilation, not scoped to the last
-- {{HistoryLookbackHours}}h. last_execution_time is used only to filter recently-active plans.
;WITH Cached AS (
    SELECT
          qs.query_hash
        , qs.query_plan_hash
        , qs.execution_count
        , qs.total_worker_time
        , qs.total_elapsed_time
        , qs.total_logical_reads
        , qs.total_logical_writes
        , qs.max_worker_time
        , qs.last_execution_time
        , pa.dbid
        , st.objectid
        , ROW_NUMBER() OVER (PARTITION BY qs.query_hash, pa.dbid, st.objectid
                             ORDER BY qs.total_worker_time DESC)  AS cpu_rank
    FROM sys.dm_exec_query_stats      AS qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle)    AS st
    OUTER APPLY (SELECT TRY_CONVERT(int, a.value) AS dbid    -- also set for ad hoc and prepared statements
                 FROM sys.dm_exec_plan_attributes(qs.plan_handle) AS a
                 WHERE a.attribute = N'dbid')          AS pa
    WHERE qs.last_execution_time >= DATEADD(HOUR, -{{HistoryLookbackHours}}, GETDATE())
)
SELECT TOP ({{TopN}})
      SUM(execution_count)                                            AS execution_count
    , COUNT(*)                                                        AS cached_statements
    , SUM(total_worker_time)                                          AS total_worker_time_microsec
    , SUM(total_worker_time) / 1000                                   AS total_worker_time_ms
    , SUM(total_worker_time) / NULLIF(SUM(execution_count), 0)        AS worker_time_per_exec_microsec
    , (SUM(total_worker_time) / NULLIF(SUM(execution_count), 0)) / 1000 AS worker_time_per_exec_ms
    , SUM(total_elapsed_time) / 1000                                  AS total_elapsed_time_ms
    , SUM(total_logical_reads)                                        AS total_logical_reads
    , SUM(total_logical_writes)                                       AS total_logical_writes
    , MAX(max_worker_time) / 1000                                     AS max_worker_time_ms
    , MAX(last_execution_time)                                        AS last_execution_time
    , DB_NAME(dbid)                                                   AS database_name
    , OBJECT_NAME(objectid, dbid)                                     AS object_name
    , query_hash
    , MAX(CASE WHEN cpu_rank = 1 THEN query_plan_hash END)            AS query_plan_hash
FROM Cached
GROUP BY query_hash, dbid, objectid
HAVING SUM(execution_count) >= {{MinExecutionCount}}
    OR SUM(total_worker_time) >= {{MinTotalWorkerTimeUs}}  -- either minimum keeps the shape (1 second of CPU at default)
ORDER BY SUM(total_worker_time) DESC
OPTION (MAXDOP 1);
```

Each row is one statement shape (`query_hash`) in one database and object. `cached_statements`
counts the cache entries added up: ad hoc statements that differ only in their literal values
are cached one by one, each with one or a few executions, and only their sum shows their cost.
`query_plan_hash` is the plan of the costliest entry, for Step 7a. `database_name` comes from the
plan's `dbid` attribute, which is set for ad hoc and prepared statements too (the text's `dbid`
is NULL for them). The view is server-wide: keep to the databases the user asked about. A shape
is kept when it reaches either minimum: a statement that runs a few times at a high cost per run
matters as much as a frequent one.

Rows with high `worker_time_per_exec_ms` or extreme `execution_count` × `worker_time_per_exec_ms`
products are strong candidates for the Step 7 shortlist.

A statement that ends in an error is not counted in `sys.dm_exec_query_stats`, so the CPU it
used before failing is missing above. For stored procedures, `sys.dm_exec_procedure_stats`
counts every call: run this as well, and read a procedure whose CPU is well above the sum of its
statements' rows above as one whose statements failed.

```sql
SELECT TOP ({{TopN}})
      DB_NAME(ps.database_id)                                         AS database_name
    , OBJECT_NAME(ps.object_id, ps.database_id)                       AS object_name
    , ps.execution_count
    , ps.total_worker_time / 1000                                     AS total_worker_time_ms
    , ps.last_execution_time
FROM sys.dm_exec_procedure_stats AS ps
WHERE ps.last_execution_time >= DATEADD(HOUR, -{{HistoryLookbackHours}}, GETDATE())
ORDER BY ps.total_worker_time DESC
OPTION (MAXDOP 1);
```
