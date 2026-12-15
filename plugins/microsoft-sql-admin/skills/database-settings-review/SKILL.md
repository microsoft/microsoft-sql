---
name: database-settings-review
description: "Use when the user asks to review a database's options: recovery model, AUTO_CLOSE, RCSI, compatibility level, Query Store, scoped configurations. For Azure SQL service tier, use `database-config-azuresql`."
user-invocable: true
argument-hint: "[DatabaseName]"
---

# Database Settings Review

Use this skill for a comprehensive configuration and feature review of the current database.

## Safety

- Execute read-only T-SQL only.
- Never change a database option, scoped configuration, server configuration, file, feature, or
  compatibility level.
- Treat inaccessible or unsupported metadata as `Unavailable`.
- Separate observed facts from recommendations.
- Explain benefits, risks, and workload tradeoffs before recommending any change.

## Workflow

1. Use an existing authorized connection to the requested database and verify `DB_NAME()`.
   If none is named, retain the current database. Prefer the host's connected SQL tools,
   including native SSMS or VS Code MSSQL tools, when they can execute the review.
2. Load and execute
   [references/platform-and-database-properties.md](references/platform-and-database-properties.md).
   Stop when the platform is unsupported.
3. Load and execute
   [references/database-scoped-configurations.md](references/database-scoped-configurations.md).
   Evaluate every returned row, not only the highlighted settings.
4. Load and execute
   [references/query-store-and-automatic-tuning.md](references/query-store-and-automatic-tuning.md).
5. Load and execute
   [references/files-and-growth.md](references/files-and-growth.md).
6. Load and execute
   [references/feature-and-security-inventory.md](references/feature-and-security-inventory.md).
7. For SQL Server and Azure SQL Managed Instance only, load and execute
   [references/server-configurations.md](references/server-configurations.md). Mark this section
   `Unavailable` on Azure SQL Database.
8. Classify evidence using
   [references/findings-and-recommendations.md](references/findings-and-recommendations.md).
9. Produce the final response from
   [references/report-template.md](references/report-template.md), preserving all twelve sections.

## Required tool behavior

- Use the connected provider's read-query tool: native IDE SQL tools, SQL Tools MCP
  (`mssql_execute_query`), or an already configured
  [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility). Use `sql-tools-mcp-setup`
  only when no usable SQL connection/tool is available; it asks before installation/configuration.
- If a provider exposes only another database on the same SQL Server/Managed Instance, use its
  database selector when available. Otherwise static target-qualified catalog reads may collect
  evidence, with identifiers correctly quoted and database filters naming the requested database.
  Preserve platform/version guards and label probes that cannot run in that context `Unavailable`.
  Do not mistake `DB_NAME()`/`DB_ID()` from the provider's default database for the requested one,
  or bypass a read-only refusal with `USE` or database-qualified dynamic execution.
- Use the reference queries with their platform and metadata guards, applying only the target
  qualification described above when the connection cannot select the requested database.
- Do not replace a failed query with an unguarded approximation.
- Preserve permission failures as `Unavailable - insufficient permission`.
