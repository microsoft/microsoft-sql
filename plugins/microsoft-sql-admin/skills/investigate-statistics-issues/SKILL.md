---
name: investigate-statistics-issues
description: "Use when row estimates are far from actual rows, a query is fast for older data but slow for the newest rows, statistics may be stale, or the user asks which to update or if auto-update keeps up. Has tested queries and rules common answers miss. For missing indexes, use `missing-index-analysis`."
argument-hint: "[TopN] [ModificationThresholdPct] [StaleDaysThreshold] [MinRowsInTable] [MinExecutionCount] [IncludeViews] [DatabaseFilter]"
---

# Statistics Issues Investigation

> Investigates statistics health across 20 diagnostic steps: staleness, histogram quality,
> plan cache impact, index correlation, auto-update thresholds, duplicates, and more.

## Required tools

- A SQL query tool connected to the target server and database. Prefer, in order: the SQL Tools MCP
  server that ships with the `microsoft-sql-admin` plugin (`mssql_list_database_connections`,
  `mssql_connect_database`, then `mssql_execute_query`); any other SQL tool the agent host provides
  for running T-SQL and reading result sets;
  [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility) from a terminal. The
  diagnostic queries are read-only; run `UPDATE STATISTICS`, `CREATE`/`DROP STATISTICS`, or `ALTER
  DATABASE` remediation only when the user asks for it. If the SQL Tools MCP server is not connected
  or lists no connections, follow the `sql-tools-mcp-setup` skill, which asks before installing or
  configuring anything. If no SQL tool can be made available, give the user the T-SQL to run and ask
  for the results.

## Prerequisites

- Must be connected to the target database.
- Confirm which server and database you are connected to (e.g. `SELECT @@SERVERNAME, DB_NAME(), SUSER_SNAME(), SERVERPROPERTY('EngineEdition')`).

## Establish the investigation scope

Use the trigger, table names, database, and operational impact already stated in the
request and connection context. Do not ask the user to repeat them.

- For a reported problem or a specific table, start with a focused read-only
  investigation: detect the platform, then prioritize Steps 2, 4, 6, and 11 as
  relevant to the symptom. Expand when the evidence calls for it.
- When a query is fast for older values and slow for the newest ones, also run
  Steps 7 and 12 and follow "Newest rows past the histogram" below.
- If urgency is unspecified, use that same focused approach and state the
  assumption in the report. Missing urgency alone is not a reason to stop or open
  a clarification form before running diagnostics.
- For an explicitly requested comprehensive or proactive audit, cover all 20
  steps that apply to the platform and scope.
- Ask a focused question only when the target cannot be established or conflicting
  instructions prevent a useful diagnostic. Otherwise use the supplied scope;
  a database-wide request starts with the parameter defaults below.

This authorizes read-only investigation only. Keep remediation recommendations
separate and obtain the user's authorization before applying changes.

## Newest rows past the histogram

A query that is fast for older values and slow for the newest ones usually filters on an
ever-increasing column (a date, an identity) whose newest rows were added after the
statistic was last updated. Check three things and report each one:

1. **The gap.** Compare the statistic's last histogram step with the newest value in the
   column, and read its `modification_counter` (the query at the end of Step 7).
2. **Why auto-update has not run.** Compare `modification_counter` with the auto-update
   threshold (Step 6, run for the table as its note says: as written it lists only
   statistics at least half way to their threshold). Below the threshold the statistic
   stays as it is, however often the query runs.
3. **Which cardinality estimator the database uses** (Step 12). The legacy estimator is
   in use when `LEGACY_CARDINALITY_ESTIMATION` is 1 in `sys.database_scoped_configurations`
   or `compatibility_level` is below 120. For a range past the last histogram step it
   estimates 1 row. The default estimator assumes rows have arrived since the update and
   estimates more than 1; that is still a guess, not the real count.

A 1-row estimate is what makes the optimizer pick a plan that is cheap for one row and
slow for thousands, such as nested loops that read another table once per row. Compare
the plans of a fast run and a slow run before naming the plan change (Step 4, or Query
Store).

The fix is to update the statistic after each load, on a schedule that matches the loads.
The estimator setting changes estimates for every query in the database: report it as a
finding and as a change to test, not as the first fix.

## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| TopN | 50 | Number of top results to return per step |
| ModificationThresholdPct | 10 | Percentage of rows modified to flag as stale |
| StaleDaysThreshold | 7 | Number of days since last update to flag as stale |
| MinRowsInTable | 1000 | Minimum rows in table to include in analysis |
| MinExecutionCount | 5 | Minimum plan execution count to flag plan cache issues |
| IncludeViews | 0 | Set to 1 to include indexed views in analysis |
| DatabaseFilter | NULL | Specific database name to analyze (NULL = current database). Note: This parameter is currently not implemented in the SQL queries. |

## Platform Compatibility

| EngineEdition | Platform | Key DMV Differences |
|---|---|---|
| 5 | Azure SQL Database | Single-database scope, no cross-database queries |
| 8 | Azure SQL Managed Instance | Instance-wide scope, most on-prem DMVs available |
| 12 | Fabric SQL Database | Behaves like Azure SQL Database (single-database scope) |
| 6, 11 | SQL Data Warehouse / Synapse | Not supported — statistics behavior differs significantly in DW |
| other | SQL Server on-prem / IaaS | Full DMV access including DBCC commands |

**Azure SQL Database: one database per connection.** A connection is to one database. From a user database, `sys.databases` lists only that database and `master`, `DB_ID('<other database>')` is `NULL`, and `USE` and three-part names are refused (errors 40508 and 40515). Statistics, Query Store and the catalog views used here describe the database you are connected to. When the user names another database, open a connection to it by name (the SQL tool's connect call, or `sqlcmd -d <database>`) and investigate there. Never report that a database does not exist because the current one does not list it; `sys.databases` in `master` lists them all.

## Investigation Workflow

Select the steps using the scope guidance above, and run applicable selected steps
in order. Load their queries from [references/queries.md](references/queries.md),
using the documented parameters. A focused investigation need not execute the
entire audit before reporting the cause and next actions.

The workflow covers:
1. Detecting platform and capabilities
2. Identifying stale statistics (high modification count)
3. Analyzing statistics sampling and histogram quality
4. Examining statistics usage in plan cache
5. Correlating index usage with statistics health, including identifying statistics on unused indexes
6. Detecting auto-update threshold issues
7. Analyzing statistics column details and multi-column analysis
8. Version-compatible statistics modification counter inventory
9. Incremental statistics detection
10. Statistics on computed columns
11. Correlation with missing index recommendations
12. Database-level statistics settings audit
13. Duplicate statistics detection
14. Empty histogram detection
15. Statistics bloat detection (more stats than columns)
16. Unused statistics that exceeded auto-update threshold
17. Orphaned advisor artifacts
18. Missing multi-column foreign key statistics
19. PERSIST_SAMPLE_PERCENT analysis (SQL 2016 SP1+)
20. Fullscan-to-sample regression detection

---

### Step 1: Detect Platform and Capabilities

Load [references/queries.md](references/queries.md#step-1-detect-platform-and-capabilities).
Detects engine edition, SQL version, and capability flags. Save results for routing.

- `is_unsupported_dw = 1`: **Stop** — skill does not apply to SQL DW / Synapse.
- `engine_edition = 12` (Fabric): Behaves like Azure SQL Database — proceed with all steps.

---

### Steps 2–8: Core Statistics Health Analysis

Load and execute queries from [references/queries.md](references/queries.md) for Steps 2–8.

| Step | Focus | Key Output |
|------|-------|------------|
| 2 | Stale statistics (high modification count) | `modification_percent > {{ModificationThresholdPct}}` |
| 3 | Sampling and histogram quality | Sample rate, steps used, density anomalies |
| 4 | Statistics usage in plan cache | Staleness since compile, execution count impact |
| 5 | Index usage correlation | High-use indexes with stale stats, unused indexes |
| 6 | Auto-update threshold issues | Tables near or exceeding threshold |
| 7 | Column details and multi-column analysis | Leading column type, ascending key detection, last histogram step |
| 8 | Modification counter inventory | Version-compatible modification tracking |

---

### Steps 9–12: Configuration and Environment Analysis

Load and execute queries from [references/queries.md](references/queries.md) for Steps 9–12.

| Step | Focus | Key Output |
|------|-------|------------|
| 9 | Incremental statistics detection | Partitioned tables without incremental stats |
| 10 | Statistics on computed columns | Computed column stats needing updates |
| 11 | Missing index correlation | Tables with stale stats AND missing indexes — high impact |
| 12 | Database-level settings audit | AUTO_CREATE/AUTO_UPDATE/ASYNC settings, cardinality estimator in use |

---

### Steps 13–20: Cleanup and Advanced Analysis

Load and execute queries from [references/queries.md](references/queries.md) for Steps 13–20.

| Step | Focus | Key Output |
|------|-------|------------|
| 13 | Duplicate statistics | Redundant stats sharing leading columns |
| 14 | Empty histograms | Stats with 0 rows sampled — cause 1-row estimates |
| 15 | Statistics bloat | Tables with more stats objects than columns |
| 16 | Unused stale statistics | Auto-created stats with no seeks/scans |
| 17 | Orphaned DTA artifacts | Hypothetical indexes/stats left by Database Tuning Advisor |
| 18 | Missing multi-column FK statistics | Multi-column FKs without matching statistics |
| 19 | PERSIST_SAMPLE_PERCENT (SQL 2016 SP1+) | Fullscan stats that revert to default sampling |
| 20 | Fullscan-to-sample regression | Stats that were fullscanned but reverted to sampling |

---

## Report Output

Read [references/report-template.md](references/report-template.md) before presenting the final report.

### Prioritization Guide

1. **Immediate:** Fix database settings flagged in Step 12 (auto_create/auto_update disabled)
2. **Immediate:** Update empty histograms from Step 14 — these cause 1-row estimates
3. **Critical:** Update statistics with `modification_percent > 20%`
4. **Critical:** Address tables flagged in Step 11 (stale stats + missing indexes)
5. **High:** Create missing multi-column FK statistics from Step 18
6. **High:** Enable PERSIST_SAMPLE_PERCENT for fullscan statistics (Step 19)
7. **Review:** Clean up hypothetical DTA objects from Step 17
8. **Review:** Drop duplicate statistics from Step 13

## Gotchas

- Steps 2–20 each gate on `EngineEdition NOT IN (6, 11)` — they will return an unsupported message on SQL DW / Synapse.
- `sys.dm_db_stats_properties` requires SQL 2008 R2 SP2+. On older versions, fall back to `STATS_DATE()`.
- `DBCC SHOW_STATISTICS` works on Azure SQL Database (5) for a login with SELECT on the statistic's columns; `sys.dm_db_stats_histogram` returns the same histogram as rows that a query can join and filter.
- `STRING_AGG` requires SQL 2017+. All queries use the `STUFF/FOR XML PATH` pattern for compatibility.
- `sys.dm_exec_query_plan_stats` requires SQL 2019+ with lightweight query profiling enabled.
- Statistics auto-update uses the sqrt formula (dynamic threshold) only when `compatibility_level >= 130`. The threshold is then the smaller of 500 + 20% of the rows and SQRT(1000 * rows): the square root from about 19,700 rows up, 500 + 20% below that.
- Trace flags 2389 and 2390 change the estimate for a range past the histogram only under the legacy cardinality estimator. Under the default estimator they have no effect.
- `PERSIST_SAMPLE_PERCENT` requires SQL 2016 SP1+ (major version 13).
