---
name: investigate-sql-log-io-pressure
description: "Investigate slow commits, WRITELOG waits, log throughput limits, growing or full transaction logs, truncation holdups and excessive VLFs. For PAGEIOLATCH or data-file reads, use `investigate-sql-data-io-pressure`."
argument-hint: "[TopN] [LogIoThreshold] [ConfirmLookbackMinutes] [HistoryLookbackHours] [MinExecutionCount] [MinTotalLogicalWrites]"
---

# Log IO Pressure Investigation

> For **data IO pressure** (PAGEIOLATCH waits, physical reads, buffer pool issues),
> use the **`investigate-sql-data-io-pressure`** skill instead.

## Scope

- Confirms sustained log IO pressure, then identifies log-generating sessions and checks log file latency, VLF health, and transaction patterns.
- For a broad CPU, memory and IO resource usage report, use the `resource-usage-sqlserver` skill.

## Required tools

- A read-only SQL query tool connected to the target server and database. Prefer, in order: the SQL
  Tools MCP server that ships with the `microsoft-sql-admin` plugin
  (`mssql_list_database_connections`, `mssql_connect_database`, then `mssql_execute_query`); any
  other SQL tool the agent host provides for running T-SQL and reading result sets;
  [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility) from a terminal. If the
  SQL Tools MCP server is not connected or lists no connections, follow the the SQL tools of the Visual Studio Code MSSQL extension; this plugin does not ship the standalone SQL Tools MCP server
  skill, which asks before installing or configuring anything. If no SQL tool can be made available,
  give the user the T-SQL to run and ask for the results.
- Least privilege: connect that tool with a diagnostic login that cannot write, for example one that
  holds only `VIEW SERVER PERFORMANCE STATE` (`VIEW SERVER STATE` before SQL Server 2022) or, on Azure
  SQL Database, `VIEW DATABASE PERFORMANCE STATE` or `##MS_ServerStateReader##`, plus any other read
  permission these queries need. A tool is only as read-only as the login it connects with.

## Prerequisites

- Must be connected to the target database.
- Confirm which server and database you are connected to (e.g. `SELECT @@SERVERNAME, DB_NAME(), SUSER_SNAME(), SERVERPROPERTY('EngineEdition')`).
- Step 2 queries live DMVs; run while log IO pressure is active.

## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| TopN | 10 | Number of top sessions/queries to return in each step |
| LogIoThreshold | 80 | Log write percentage threshold for confirming pressure (Azure SQL) |
| ConfirmLookbackMinutes | 10 | Window (minutes) for the resource stats confirmation check |
| HistoryLookbackHours | 12 | Lookback window (hours) for the plan-cache history query |
| MinExecutionCount | 10 | Minimum execution count for a plan to appear in Step 5 |
| MinTotalLogicalWrites | 50000 | Minimum cumulative `total_logical_writes` for Step 5 |

## Remediation Safety

- All diagnostic queries in this skill are read-only.
- Changes such as shrinking or resizing a log file are **recommendations only**.
- Never run any of them without the user's explicit confirmation for that specific command. A
  request to investigate, diagnose, or "fix" the problem is not that confirmation.
- Before asking, explain the impact: shrinking a log file causes regrowth, and growth events stall
  writes. Recommend a maintenance window and a fixed target size rather than shrinking to a minimum.

## Investigation Workflow

For slow commits or write latency, start at Step 1 and sample current activity while the symptom is present. For a growing or full log, start at Step 4. On SQL Server, a server-wide disk alert calls for the file inventory in Step 4a before choosing a database. Distinguish allocated disk space from used log space and check the current reuse wait.

---

### Step 1: Detect Platform and Confirm Log IO Pressure

> Execute with the SQL query tool. Detects the SQL Server engine edition at runtime and routes to
the appropriate DMV to confirm sustained **log IO** pressure.

| EngineEdition | Platform | DMV | Notes |
|---|---|---|---|
| 5 | Azure SQL Database | `sys.dm_db_resource_stats` | `avg_log_write_percent` — ~15s intervals, ~1h history |
| 8 | Azure SQL Managed Instance | `sys.dm_db_resource_stats` | Same as Azure SQL DB |
| 12 | Fabric SQL Database | `sys.dm_db_resource_stats` | Behaves like Azure SQL Database |
| 6 | Azure Synapse Analytics (Dedicated SQL pool) | N/A | Not supported — log IO metrics differ significantly in DW |
| 11 | Azure Synapse serverless SQL pool / Fabric Warehouse | N/A | Not supported — log IO metrics differ significantly in DW/Warehouse environments |
| other | SQL Server on-prem / IaaS | `sys.dm_os_wait_stats` | Cumulative WRITELOG waits since restart |

> **Query:** See [references/queries.md#step-1-detect-platform-and-confirm-log-io-pressure](references/queries.md#step-1-detect-platform-and-confirm-log-io-pressure)

**Interpret:** On Azure SQL Database, sustained `avg_log_write_percent` near 100% indicates the workload approached its log rate limit. SQL Server WRITELOG counters accumulate since startup or the last reset. Compare deltas over the incident window before attributing current latency or commit frequency.

| Assessment | Action |
|------------|--------|
| Log IO pressure confirmed | Proceed to Step 2 — identify active log generators |
| Intermittent spikes | Steps 2–3 to catch offenders; Step 4 for log space/VLF issues |
| No sustained pressure | Skip Step 2. Steps 3–5 for historical and structural analysis |
| `is_unsupported_dw = 1` | **Stop** — this skill does not apply to Azure Synapse (edition 6) or Synapse serverless / Fabric Warehouse (edition 11). Fabric SQL Database (edition 12) is supported. |

---

### Step 2: Real-Time Log IO Consumers — Sessions with WRITELOG Waits and Log Bytes

> Execute with the SQL query tool. Shows active sessions generating transaction log IO. Joins
`sys.dm_tran_session_transactions` and `sys.dm_tran_database_transactions` to show actual
**log bytes used** per session — a direct measure of log generation, not just write counts.

> **Query:** See [references/queries.md#step-2-real-time-log-io-consumers--sessions-with-writelog-waits-and-log-bytes](references/queries.md#step-2-real-time-log-io-consumers--sessions-with-writelog-waits-and-log-bytes)

**Interpret:** `log_bytes_used` = actual log generated by session's transaction. `log_mb_used > 10` = significant. `txn_duration_sec` = how long transaction has been open (holds log space). `log_bytes_reserved` = space reserved for rollback.

| Finding | Recommendation |
|---------|----------------|
| `WRITELOG` wait + high `log_bytes_used` | Active log generator hitting flush latency — check Step 3 |
| `log_mb_used` > 100 MB | Large transaction — batch into smaller transactions |
| Long `txn_duration_sec` (> 300s) | Long-running transaction preventing log truncation — review design |
| Many small `log_bytes_used` all on WRITELOG | Frequent small commits — batch them |

---

### Step 3: Log File Latency

> Execute with the SQL query tool. Measures log file IO latency from `sys.dm_io_virtual_file_stats`,
filtered to **LOG** files only. This isolates log write performance from data file performance.

> **Azure SQL context:** In Azure SQL Database, log write metrics reflect the workload behavior within
the service tier's **log rate governance** limits. High write latency typically indicates the database is
approaching or hitting its maximum log throughput — not that the underlying storage is slow.

> **Query:** See [references/queries.md#step-3-log-file-latency](references/queries.md#step-3-log-file-latency)

**Interpret:** `avg_log_write_latency_ms > 5` = slow log flushes (healthy OLTP < 2ms). `avg_bytes_per_write < 4KB` = many tiny commits. Values are **cumulative since restart**.

| Finding | Recommendation |
|---------|----------------|
| `avg_log_write_latency_ms > 5` (on-prem) | Dedicate a fast drive (SSD/NVMe) for transaction log |
| `avg_log_write_latency_ms > 5` (Azure SQL) | Hitting log throughput limit — scale up tier |
| Small `avg_bytes_per_write` (< 4KB) | Too many small commits — batch DML operations |
| High `log_reads` | Frequent rollbacks or replication reads — investigate aborted transactions |

---

### Step 4: Transaction Log Space, VLF Health, and Reuse Blockers

> Execute with the SQL query tool. Analyzes transaction log space usage, Virtual Log File (VLF) count,
and identifies what is preventing log truncation. Excessive VLFs cause log IO overhead; log reuse
blockers cause log growth.

#### Step 4a: Log Space Usage

> **Note:** `log_space_in_bytes_since_last_backup` requires SQL Server 2014+ or Azure SQL.
On older versions (SQL 2012), this column is omitted.

> **Query:** See [references/queries.md#step-4a-log-space-usage](references/queries.md#step-4a-log-space-usage)

#### Step 4b: VLF Count and Log Stats

> **Note:** `sys.dm_db_log_stats` requires SQL Server 2016 SP2+ or Azure SQL. On older versions,
this step returns a compatibility message.

> **Query:** See [references/queries.md#step-4b-vlf-count-and-log-stats](references/queries.md#step-4b-vlf-count-and-log-stats)

#### Step 4c: Active Transactions Holding Log Space

> **Query:** See [references/queries.md#step-4c-active-transactions-holding-log-space](references/queries.md#step-4c-active-transactions-holding-log-space)

**Interpret:**

- **4a:** Compare used MB with the file size. A high volume of log generated since the last backup can reflect heavy writes. On SQL Server, check `msdb.dbo.backupset` for the most recent full and log backups and report any limits on retained history.
- **4b:** Report the current truncation holdup. `LOG_BACKUP` means log backup is required for reuse. `ACTIVE_TRANSACTION` means an active transaction is retaining log. `NOTHING` means no current holdup. Truncation frees space for reuse inside the file.
- **4c:** For `ACTIVE_TRANSACTION`, inspect the earliest visible begin LSN in this database. A sleeping session with a small logged change can hold the log ahead of a much larger, newer transaction. Report the session ID, host name and begin time together so the operator can find the owning client. If the host or transaction is unavailable, say which evidence is missing.

| Finding | Recommendation |
|---------|----------------|
| `used_log_space_pct > 80%` | Check allocated size, used space and the current reuse wait in the affected database. |
| High VLF count | Review file size, growth history and recovery impact before proposing a maintenance window. |
| `LOG_BACKUP` holdup | **SQL Server:** Check [log backup prerequisites](references/queries.md#sql-server-log-backup-prerequisites) in the affected database. If a new FULL or BULK_LOGGED database needs its first data backup, recommend a full backup before starting regular log backups. For an initialized chain, check the last successful log backup and its schedule. **Azure SQL MI, Azure SQL DB and Fabric SQL Database:** Check service-managed backups and escalate a persistent holdup. |
| `ACTIVE_TRANSACTION` holdup | Resolve the long-running transaction from Step 4c |
| Long-running transactions (> 5 min) | Review application code for missing COMMIT/ROLLBACK |

---

### Step 5: Log-Intensive Patterns — Historical Write-Heavy Queries

> Execute with the SQL query tool. Identifies queries from the plan cache with the highest cumulative
`total_logical_writes`, which generate the most transaction log. These are the primary candidates for
batching or rewriting to reduce log IO pressure.

> **Query:** See [references/queries.md#step-5-log-intensive-patterns--historical-write-heavy-queries](references/queries.md#step-5-log-intensive-patterns--historical-write-heavy-queries)

**Interpret:** `logical_writes_per_exec > 1000` = write-heavy query. High `execution_count` + moderate writes = massive aggregate log generation. `max_logical_writes >> avg` = variable, possibly parameter-sensitive.

| Finding | Recommendation |
|---------|----------------|
| `logical_writes_per_exec` > 10K | Batch into smaller chunks (5K–10K rows per batch with COMMIT between) |
| High execution count + moderate writes | Wrap related operations in explicit transactions to reduce flush frequency |
| INSERT-heavy workloads | Consider minimal logging (BULK INSERT with TABLOCK in SIMPLE/BULK_LOGGED) |

---

## Report Output

After completing all steps, read [references/report-template.md](references/report-template.md) and present the investigation results using that template.

## Root Cause Assessment

Use [references/root-cause-guide.md](references/root-cause-guide.md) to determine the root cause and recommended next steps based on findings from all steps.
