# Read existing actual-plan evidence

Use already captured runtime evidence before proposing another workload execution.
Reading a last actual plan and statement counters is metadata inspection; it does
not execute the user's query. Respect the requested database/object scope and
permissions. Do not enable `LAST_QUERY_PLAN_STATS`, trace flag 2451, change cache
state, recompile, or rerun the workload to obtain missing evidence without the
separate authorization those actions require.

## Availability and identity

On SQL Server 2019 and later, `sys.dm_exec_query_plan_stats(plan_handle)` can return
a last known actual plan when capture was already enabled and the plan is cached.
It may return no XML or only a simplified plan. Inspect the actual runtime nodes
before claiming per-operator rows, time, memory or spills. Report unavailable
counters rather than inventing values or substituting estimates.

SQL Server 2019 requires `VIEW SERVER STATE`; SQL Server 2022 and later require
`VIEW SERVER PERFORMANCE STATE`. Cloud permission scopes differ: verify the
target's supported capability and access, and report denial without granting
privileges. Do not send this SQL Server 2019+ example to an older or unsupported
engine.

Match the database, object, plan handle and statement offsets; retain cache and
execution timestamps. Cached last-runtime evidence and Query Store interval
aggregates can represent different executions. Neither a matching query name nor
a plan's compile timestamp proves that its runtime counters belong to the incident.
Query Store's compiled XML and `sys.dm_exec_query_plan` are not substitutes for an
actual runtime plan.

## Bounded stored-procedure example

Run in the authorized database. Replace `{{ProcedureNameSqlLiteral}}` with the
schema-qualified procedure name, escaping any single quote as two quotes. A missing
object or cache entry returns no matching evidence. The example reads at most 20
statement rows and five cached plan captures; it does not execute the procedure.

```sql
DECLARE @ProcedureId int = OBJECT_ID(N'{{ProcedureNameSqlLiteral}}', N'P');
SELECT TOP (20)
       qs.plan_handle, qs.plan_generation_num,
       qs.statement_start_offset, qs.statement_end_offset,
       qs.creation_time, qs.last_execution_time, qs.execution_count,
       qs.last_rows, qs.last_grant_kb, qs.last_used_grant_kb,
       qs.last_spills AS last_spill_pages,
       qs.total_spills AS total_spill_pages
FROM sys.dm_exec_query_stats AS qs
JOIN sys.dm_exec_procedure_stats AS ps ON ps.plan_handle = qs.plan_handle
WHERE ps.database_id = DB_ID() AND ps.object_id = @ProcedureId
ORDER BY qs.last_execution_time DESC, qs.statement_start_offset;

SELECT TOP (5)
       ps.plan_handle, ps.cached_time, ps.last_execution_time,
       actual.query_plan
FROM sys.dm_exec_procedure_stats AS ps
OUTER APPLY sys.dm_exec_query_plan_stats(ps.plan_handle) AS actual
WHERE ps.database_id = DB_ID() AND ps.object_id = @ProcedureId
ORDER BY ps.last_execution_time DESC;
```

For an ad hoc statement, use a specific plan handle and statement identity already
resolved within the authorized scope. Do not expand this procedure lookup into a
server-wide harvest of query texts or plans. If a result is truncated, use a bounded
projection of the needed XML nodes or an approved artifact; do not treat a partial
preview as the complete plan.

## Interpret the measurements

- `last_spills` and `total_spills` count pages spilled, not spill events. A positive
  statement counter proves spilling in its measured scope; use matching actual
  XML to attribute it to operators. Do not infer which operator spilled from an
  estimated plan or from table-variable tempdb allocation alone.
- Grant columns ending in `_kb` are in KB. Report their source and scope alongside
  granted/used memory from the actual plan.
- Query Store `*_tempdb_space_used` values count 8-KB pages: convert to MiB with
  `pages * 8.0 / 1024`, not `pages / 1024`. They are not peak concurrent tempdb use.
- A missing last actual plan does not invalidate independently available statement
  spill counters, but it can prevent operator attribution. State that limitation.

References: [last actual plans](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-exec-query-plan-stats-transact-sql),
[cached statement counters](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-exec-query-stats-transact-sql),
[Query Store units](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-query-store-runtime-stats-transact-sql).
