# Optional command-derived dependency indicators

Run this only when the user explicitly authorizes inspection of job-step command contents.
History-message or ordinary metadata permission is insufficient, even though this query returns
only lengths and flags. If command inspection is excluded, skip it and finish the authorized
investigation with the limitation recorded. Do not request optional access just to fill a report.

Bind `{{JobNameSqlLiteral}}` using the escaping rules in [queries.md](queries.md).
This does not authorize returning command text, prefixes, credentials or executing the command.

```sql
DECLARE @JobName sysname = N'{{JobNameSqlLiteral}}';

SELECT
    s.step_id,
    s.step_name,
    s.subsystem,
    LEN(s.command) AS command_length,
    CASE WHEN s.command IS NULL OR s.command = N'' THEN 0 ELSE 1 END AS has_command,
    CASE WHEN s.command LIKE N'%\\%' THEN 1 ELSE 0 END AS may_use_unc_path,
    CASE WHEN s.command LIKE N'%http://%' OR s.command LIKE N'%https://%' THEN 1 ELSE 0 END
        AS may_use_external_endpoint,
    CASE WHEN s.command LIKE N'%sp_send_dbmail%' THEN 1 ELSE 0 END AS may_use_database_mail,
    CASE WHEN s.command LIKE N'%OPENQUERY%' OR s.command LIKE N'%EXEC% AT %'
        THEN 1 ELSE 0 END AS may_use_linked_server,
    CASE WHEN s.command LIKE N'%Password=%' OR s.command LIKE N'%Pwd=%'
           OR s.command LIKE N'%Token=%' OR s.command LIKE N'%Secret=%'
        THEN 1 ELSE 0 END AS contains_sensitive_value_marker
FROM msdb.dbo.sysjobs AS j
INNER JOIN msdb.dbo.sysjobsteps AS s ON s.job_id = j.job_id
WHERE j.name = @JobName
ORDER BY s.step_id;
```

These are indicators, not proof of dependency use or command safety. A false marker does not
establish absence of secrets. Validate a dependency only through an approved non-destructive check
under the effective execution identity. Report that command-derived metadata was inspected;
distinguish that from returning raw command text, which this query does not do.
