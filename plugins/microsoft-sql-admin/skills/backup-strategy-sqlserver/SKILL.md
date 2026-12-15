---
name: backup-strategy-sqlserver
description: "Use when the user asks to review or design a SQL Server or Managed Instance backup strategy, or whether the recovery model and backup schedule meet an RPO. For Azure SQL Database, use `backup-history-azuresql`."
user-invocable: true
---

# Backup Strategy Analysis — SQL Server

Use this skill when the user asks about database backup strategy, backup jobs, maintenance plans, or backup recommendations on **SQL Server** or **Managed Instance**.

> **Platform Guard**: This skill targets Engine Edition 1–4 or 8. For Azure SQL Database (5) or Fabric SQL database (12), use `backup-history-azuresql` instead. Edition 11 serverless/analytics endpoints are outside these database-backup workflows; identify the product before choosing a supported recovery workflow.

## Scope

- Reviews or designs the backup strategy: recovery model, `msdb` backup history, backup Agent jobs, maintenance plans, and the RPO the current strategy achieves.
- Also checks a recovery model and full, differential and log backup schedule that the user supplies against a target RPO (for example, log backups every 90 minutes against a 60-minute RPO).

## Required tools

- A SQL query tool connected to the target server and database. Prefer, in order: the SQL Tools MCP
  server that ships with the `microsoft-sql-admin` plugin (`mssql_list_database_connections`,
  `mssql_connect_database`, then `mssql_execute_query`); any other SQL tool the agent host provides
  for running T-SQL and reading result sets;
  [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility) from a terminal. If the
  SQL Tools MCP server is not connected or lists no connections, follow the `sql-tools-mcp-setup`
  skill, which asks before installing or configuring anything. If no SQL tool can be made available,
  give the user the T-SQL to run and ask for the results.

## Data Collection Steps

1. **Server and database name, current date** — include the current date in the report header
2. **Default backup directory** — run `SELECT SERVERPROPERTY('InstanceDefaultBackupPath') AS DefaultBackupDirectory;` (SQL Server 2019+). If it returns NULL (older versions, or Managed Instance, which backs up to URL), ask the user for the backup directory or report it as unknown
3. **Available backups** — for the target database, read recent full, differential and log backups from `msdb.dbo.backupset`. Include finish time, type, `is_copy_only`, and first and last LSNs. Report the most recent conventional full and any newer copy-only full separately. Local history may have been purged or the backup may have run on another replica.
4. **Backup maintenance plans** — execute `GetBackupMaintenancePlansForCurrentDatabase`
5. **Backup agent jobs** — execute `GetExistingBackupAgentJobsForCurrentDb`
6. **Recovery model** — execute `GetDatabaseRecoveryModel`

## SQL Queries

### Latest backups by type
```sql
WITH recent AS (
    SELECT type, is_copy_only, backup_finish_date, first_lsn, last_lsn,
           ROW_NUMBER() OVER (
               PARTITION BY type, is_copy_only
               ORDER BY backup_finish_date DESC, backup_set_id DESC
           ) AS recency
    FROM msdb.dbo.backupset
    WHERE database_name = DB_NAME() AND type IN ('D', 'I', 'L')
)
SELECT CASE type WHEN 'D' THEN 'Full' WHEN 'I' THEN 'Differential' WHEN 'L' THEN 'Log' END AS BackupType,
       is_copy_only, backup_finish_date, first_lsn, last_lsn
FROM recent
WHERE recency = 1
ORDER BY backup_finish_date DESC;
```

### GetExistingBackupAgentJobsForCurrentDb
```sql
SELECT
    j.job_id,
    j.name AS JobName,
    js.step_id,
    js.step_name,
    js.command
FROM msdb.dbo.sysjobs AS j
INNER JOIN msdb.dbo.sysjobsteps AS js ON j.job_id = js.job_id
WHERE (js.command LIKE '%BACKUP DATABASE%' AND js.command LIKE '%' + DB_NAME() + '%')
   OR (js.command LIKE '%BACKUP LOG%' AND js.command LIKE '%' + DB_NAME() + '%')
   OPTION (MAXDOP 1);
```

### GetDatabaseRecoveryModel
```sql
SELECT d.recovery_model_desc AS RecoveryModel, d.state_desc AS DatabaseState,
       r.database_id AS VisibleRecoveryStatus, r.last_log_backup_lsn
FROM sys.databases AS d
LEFT JOIN sys.database_recovery_status AS r ON r.database_id = d.database_id
WHERE d.database_id = DB_ID()
OPTION (MAXDOP 1);
```

Run this query while connected to the affected database. In an online SQL Server database using FULL or BULK_LOGGED recovery, a visible recovery-status row with a NULL `last_log_backup_lsn` means a current data backup is needed before log backups can start. If the row is unavailable, report the evidence gap. A switch from SIMPLE can explain this condition when independently observed.

On SQL Server, check a failing backup job's last step error and whether the job and schedule are enabled. A copy-only full can be restored. It preserves the differential base and leaves log backups unavailable after a switch from SIMPLE until a conventional data backup starts the chain. If a new data backup is needed, recommend fixing the job error, taking a conventional full, then taking and verifying a log backup. Check the recurring log-backup interval against the requested RPO. On Managed Instance, review the service-managed backup policy separately from user copy-only backups.

### GetBackupMaintenancePlansForCurrentDatabase
```sql
SELECT name, package_data
FROM (
    SELECT
        p.name,
        p.id,
        CAST(CAST(p.packagedata AS VARBINARY(MAX)) AS VARCHAR(MAX)) AS package_data
    FROM msdb.dbo.sysssispackages AS p
    JOIN msdb.dbo.sysssispackagefolders AS pf ON p.folderid = pf.folderid
    WHERE foldername = 'Maintenance Plans'
) AS tab
WHERE package_data LIKE '%Back Up Database Task%' AND package_data LIKE '%' + DB_NAME() + '%'
OPTION (MAXDOP 1);
```

## Report Template

```
## Database Backup Strategy
Database: {{ current database name}}
Recovery Model: {{ current database's recovery model}}
Default Backup Directory: {{ server's current backup directory}}
Date: {{current date in YYYY-MM-DD format}}

### Available Backups
{{Include list of all available backups and their types (use words, not special codes)}}

### Backup Maintenance Plans
{{Include list of all backup maintenance plans related to backups for the current database}}

### Backup Agent Jobs
{{Include list of all backup agent jobs related to backups for the current database}}

### Backup Strategy Summary
{{Include: summary of the backup strategy for the current database and if possible the RPO the current strategy provides.}}

### Recommendations
{{Include: any recommendations for improving the backup strategy for the current database. Show any BACKUP or job-creation T-SQL as a script to review, with its impact; do not run it without the user's explicit confirmation.}}
```

## Behavioral Guidance

### Confirmation Gate for State-Changing Commands

- The data collection queries above are read-only.
- `BACKUP DATABASE`, `BACKUP LOG`, `ALTER DATABASE ... SET RECOVERY ...`, and creating or changing
  SQL Agent backup jobs or schedules (`sp_add_job`, `sp_add_jobstep`, `sp_add_jobschedule`,
  `sp_update_job`, and similar), or maintenance plans, change server state. Present them as
  recommendations or scripts only.
- Never run any of them without the user's explicit confirmation for that specific command. A
  request to analyze or design a backup strategy is not that confirmation.
- Before asking, explain the impact. A backup consumes I/O, CPU and destination space. A conventional full becomes the new differential base. A conventional log backup extends the current log chain. A new job runs on its schedule until disabled or deleted. Switching to SIMPLE breaks the log chain. Switching back requires a new data backup to start a new chain and cannot recover the intervening gap.

### Creating Database Backups

If the user asks to **create** a database backup (the confirmation gate above applies):

1. **Gather first:**
   - Server's default backup location
   - Database's current recovery model
   - Date and time of last full backup
2. **Defaults:**
   - Use the current database name unless told otherwise
   - Use the server's default backup location unless told otherwise
3. **Present the `BACKUP` command** with its target path, type, and options (for example
   `COPY_ONLY` for an ad hoc backup that must not change the backup chain), explain the impact, and
   run it only after the user explicitly confirms that command.

### Determining Potential Data Loss

If the user asks about **potential data loss** from a restore:

1. Verify server version — if Azure SQL DB, provide PITR guidance and stop.
2. Check the recovery model and available restore sequence. Identify a usable data backup and, where applicable, the continuous log backups on its recovery path. Use backup times, LSNs and recovery forks. Leave backup device paths out of the report.
3. Report the latest supported recovery point and the time window at risk. Under FULL or BULK_LOGGED recovery, explain whether a tail-log backup might extend recovery. Under SIMPLE, use the latest usable full or differential backup. When history is missing, ask for backup inventory or media before ruling out recovery.
4. Distinguish an estimated time window from actual lost transactions. Report the backup evidence, recovery point and remaining uncertainty. Confirm restorability with a test restore on a separate database when authorized.

## References

- [Database recovery status](https://learn.microsoft.com/sql/relational-databases/system-catalog-views/sys-database-recovery-status-transact-sql)
- [Changing the recovery model](https://learn.microsoft.com/sql/relational-databases/backup-restore/view-or-change-the-recovery-model-of-a-database-sql-server)
- [Copy-only backups](https://learn.microsoft.com/sql/relational-databases/backup-restore/copy-only-backups-sql-server)
- [Tail-log backups](https://learn.microsoft.com/sql/relational-databases/backup-restore/tail-log-backups-sql-server)
