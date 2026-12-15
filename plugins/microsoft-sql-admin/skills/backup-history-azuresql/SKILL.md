---
name: backup-history-azuresql
description: "Use when the user asks for backup history, the latest backups or backup retention on Azure SQL Database or Fabric SQL Database. For SQL Server or Managed Instance, use `backup-strategy-sqlserver`."
user-invocable: true
---

# Backup History — Azure SQL Database / Fabric SQL Database

Use this skill when the user asks about backups, backup history, retention, or data recovery on **Azure SQL Database** or **Fabric SQL Database**.

> **Platform Guard**: Verify `SERVERPROPERTY('EngineEdition')`: this skill targets 5 (Azure SQL Database) or 12 (Fabric SQL database). For SQL Server or Managed Instance (1–4, 8), use `backup-strategy-sqlserver`. Edition 11 identifies Synapse serverless SQL pools and Fabric warehouse or analytics endpoints, not Fabric SQL database and not the serverless compute tier of Azure SQL Database (which reports edition 5 and is in scope); do not run this workflow there or infer backup capabilities from the Fabric name alone. See [EngineEdition values](https://learn.microsoft.com/sql/t-sql/functions/serverproperty-transact-sql).

## Required tools

- A read-only SQL query tool connected to the target database. Prefer, in order: the SQL Tools MCP
  server that ships with the `microsoft-sql-admin` plugin (`mssql_list_database_connections`,
  `mssql_connect_database`, then `mssql_execute_query`); any other SQL tool the agent host provides
  for running T-SQL and reading result sets;
  [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility) from a terminal. If the
  SQL Tools MCP server is not connected or lists no connections, follow the `sql-tools-mcp-setup`
  skill, which asks before installing or configuring anything. If no SQL tool can be made available,
  give the user the T-SQL to run and ask for the results.
- Least privilege: connect that tool with a diagnostic login that cannot write, for example one that
  holds only `VIEW SERVER PERFORMANCE STATE` (`VIEW SERVER STATE` before SQL Server 2022) or, on Azure
  SQL Database, `VIEW DATABASE PERFORMANCE STATE` or `##MS_ServerStateReader##`, plus any other read
  permission these queries need. A tool is only as read-only as the login it connects with.

## SQL Queries

### GetLatestBackupHistory
```sql
SELECT TOP 100
  backup_file_id,
  backup_start_date,
  backup_finish_date,
  CASE
    WHEN backup_type = 'D' THEN 'Full database backup'
    WHEN backup_type = 'I' THEN 'Incremental or differential backup'
    WHEN backup_type = 'L' THEN 'Log backup'
  END AS backup_type,
  CASE
    WHEN in_retention = 0 THEN 'Out of retention'
    WHEN in_retention = 1 THEN 'In retention'
  END AS retention_status
FROM sys.dm_database_backups
ORDER BY backup_finish_date DESC
OPTION (MAXDOP 1);
```

The query returns all backup types. If the user requests one type, add a `WHERE
backup_type = 'D'`, `'I'`, or `'L'` filter before `ORDER BY`; there is no
`$BackupType` parameter in this query.

### GetBackupHistorySummary
```sql
SELECT
  CASE backup_type
    WHEN 'D' THEN 'Full database backup'
    WHEN 'I' THEN 'Differential backup'
    WHEN 'L' THEN 'Log backup'
  END AS backup_type,
  CASE in_retention WHEN 1 THEN 'In retention' ELSE 'Out of retention' END AS retention_status,
  COUNT(*) AS backups,
  MIN(backup_start_date) AS earliest_start,
  MAX(backup_finish_date) AS latest_finish
FROM sys.dm_database_backups
GROUP BY backup_type, in_retention
ORDER BY backup_type, in_retention DESC
OPTION (MAXDOP 1);
```

Run the summary first. A running database gets a log backup every few minutes, so the 100 newest rows of
`GetLatestBackupHistory` cover only a few hours and are nearly all log backups; the full backup that restores
start from is usually far beyond them. For the rows that matter, filter `GetLatestBackupHistory` by type or by
date instead of raising `TOP`.

Report the observed records and `in_retention` status separately from the configured
retention policy. Neither the oldest returned row nor an empty result establishes
the policy or proves whether the database is recoverable. Check the service tier:
on Azure SQL Hyperscale, this DMV returns no rows because backups use snapshots.
Use the product's backup/PITR information for that tier; do not report missing
backups from this empty result. See [DMV behavior and permissions](https://learn.microsoft.com/sql/relational-databases/system-dynamic-management-objects/sys-dm-database-backups-azure-sql-database).

Reading the rows:

- **`Out of retention` does not mean lost or unusable.** The view also lists the full, differential and log
  backups that precede the oldest restorable point, because point-in-time restores inside the retention period
  start from them. A full backup marked `Out of retention` can be the base of every restore that is still
  possible, and the oldest listed row is normally older than the retention period.
- **What can be restored** is any moment inside the retention period counted back from now, not every moment
  the listed rows span. A restore to a moment uses the latest full backup finished before it, the latest
  differential after that full backup and before the moment (if there is one), and the log backups from there on.
- **The retention period in force** is not a column of the view, but the place where `in_retention` changes
  among the log backups shows it to within one log-backup interval: the age of the oldest log backup still
  `In retention`. The flag is worked out when the query runs, so it moves as time passes.
- **A silence in the history is not by itself a failure.** A serverless database (a service objective
  with `_S_`, for example `GP_S_Gen5_1`) that auto-paused takes no backups while it is paused, and they start again when
  it resumes. Before reporting missed backups, check whether the database was running:
  `sys.resource_stats` in the logical server's `master` has rows for a database only while it runs, and
  `sqlserver_start_time` in `sys.dm_os_sys_info` shows when it last started.
- **Where the view is empty for another reason:** on SQL Server, and in a local Azure SQL Database container
  (which reports edition 5 and a placeholder service objective), the view exists and returns no rows because no
  service takes backups there. Say that; do not report missing backups.

## Platform-Specific Guidance

### Azure SQL Database
- The table `msdb.dbo.backupset` is **not available** in Azure SQL Database. Use `sys.dm_database_backups` instead.
- Short-term (point-in-time restore) retention is a setting of each database: 7 days by default, configurable from 1 to 35 days (1 to 7 on the Basic tier). The Azure portal, Azure CLI and PowerShell show and change it; guide the user there for retention configuration. Long-term retention is a separate policy.
- For backup/restore and disaster recovery questions, focus on Point-In-Time Restore (PITR) and geo-replication capabilities.

### Fabric SQL Database
- The default short-term retention period is **7 days**; the Fabric portal supports
  configuring **1–35 days**. Report the observed setting when supplied; do not
  substitute the default for an unknown or explicitly configured policy. See
  [Fabric backup retention](https://learn.microsoft.com/fabric/database/sql/backup).
- Only short-term retention backups are supported. No long-term retention backup support.
- Fabric SQL Database does not support the `BACKUP` command. Use the service's PITR
  workflow for recovery. A SqlPackage `.bacpac` export is a separate logical export,
  not a replacement for the service's backup chain or point-in-time restore.

## Behavioral Guidance

- When asked about data loss or system crash recovery, focus on the product's HA and GeoDR functionality.
- When asked general questions about backup, mention the 3 types: full, differential, and transaction log.
- To get backup information, use `GetBackupHistorySummary` and `GetLatestBackupHistory` — not `msdb.dbo.backupset`.
