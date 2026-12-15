---
name: connectivity-troubleshoot
description: "Use when a client can't connect or gets a connection error (timeout, 53/10060/10061, SQLSTATE 08001, TLS, firewall 'IP not allowed', 4060). For login or permission issues, use `authentication-diagnostics`."
user-invocable: true
argument-hint: "[ErrorCode] [LoginName] [IPAddress] [Category]"
---

# Connectivity

Use this skill when the user asks to test connectivity, verify a connection, check if they can connect, or validate database access.

## Scope

- Covers DNS, TCP and timeout failures (53, 10060, 10061, SQLSTATE 08001), TLS and pre-login handshakes, Azure firewall rejections (40615, client IP address not allowed), login and database-open errors at connect time (18456, 4060), and transient service errors.
- Separate transport from identity and database access, and do not assume a generic login failure means Microsoft Entra authentication. For deeper login, token, principal or permission diagnosis, use `authentication-diagnostics`.

## Azure SQL Database specialization

For Azure SQL Database (EngineEdition 5), use the [Azure error index](references/azure-sql/references/error-codes.md)
to look up an unfamiliar number. Open [Azure-specific guidance](references/azure-sql/guidance.md)
when the refusal involves public access, subnet rules, or a severity-10 message whose number the client omitted.

### Azure errors and authentication handoff

Read error number, severity and driver output together. An informational severity-10 message can accompany a successful process exit, so `sqlcmd` exit status alone does not establish success. Check the actual client version and behavior. Separate DNS/TCP/TLS failures from authentication or database-access failures; hand login/token/principal/grant diagnosis to `authentication-diagnostics`. Retry transient service/resume failures with bounds, not permanent credential failures. Do not open a firewall or broaden permissions as an automatic diagnostic step.


## Required tools

- No SQL session is needed to diagnose a failing initial connection. For server-side checks only,
  use a read-only SQL query tool connected to the intended target. Prefer, in order: the SQL
  Tools MCP server that ships with the `microsoft-sql-admin` plugin (`mssql_list_database_connections`,
  `mssql_connect_database`, then `mssql_execute_query`); any other SQL tool the agent host provides for
  running T-SQL and reading result sets;
  [`sqlcmd`](https://learn.microsoft.com/sql/tools/sqlcmd/sqlcmd-utility) from a terminal. If the SQL
  Tools MCP server is not connected or lists no connections, follow the SQL tools of the Visual Studio Code MSSQL extension; this plugin does not ship the standalone SQL Tools MCP server,
  which asks before installing or configuring anything. If no SQL tool can be made available, give the
  user the T-SQL to run and ask for the results.
- Least privilege: connect that tool with a diagnostic login that cannot write, for example one that
  holds only `VIEW SERVER PERFORMANCE STATE` (`VIEW SERVER STATE` before SQL Server 2022) or, on Azure
  SQL Database, `VIEW DATABASE PERFORMANCE STATE` or `##MS_ServerStateReader##`, plus any other read
  permission these queries need. A tool is only as read-only as the login it connects with.

## Remediation Safety

- All diagnostic queries in this skill are read-only.
- The resolutions it reports (`ALTER USER ... WITH LOGIN`, `DROP USER`, `ALTER LOGIN ... ENABLE`,
  and granting server access) change security principals. They are **recommendations only**.
- Never run any of them without the user's explicit confirmation for that specific command. A
  request to investigate, diagnose, or "fix" the problem is not that confirmation.
- Before asking, state the principal, the change, and how to undo it.
- The same approval requirement applies to firewall rules, public network access, TLS policy,
  permissions and scaling. Do not change any of them to test a hypothesis.

## Investigation Workflow

Execute these steps in order based on user symptoms. Use the `QueryExecutedAtUTC` value returned by the `ConnectivityChecker` query (or the current system date) for the report header date.

### Pre-Connection Troubleshooting

Start where the failure occurs: inside the app's container, VM, or service, with its driver
version, network, trust store, identity, server name and database. Capture the failure stage,
SQLSTATE, native number/state and redacted provider message; never request a token or full string.

1. Resolve the configured server name there (`nslookup <server>`), then test the configured TCP
   port (`Test-NetConnection <server> -Port <port>` on Windows). TCP success is not a SQL login.
2. Try a bounded open using the same driver and credential source. For TLS chain failures,
   inspect the presented chain and the runtime's trusted roots/intermediates. For name mismatch,
   compare the intended connection name with the certificate SAN. For an algorithm mismatch,
   check driver/OS protocol and cipher support. Keep certificate verification enabled.
3. If login fails, distinguish SQL versus Entra authentication and the requested database before
   suggesting any fix. A successful `sqlcmd` or MCP probe is a comparison, not proof of the
   app's identity, trust store or network path. If no session is available, report client evidence;
   do not require a DMV query or elevate access to complete the diagnosis.

### Step 1: Verify Connection Status

Connect using the host's SQL tool, or with `sqlcmd` (for example `sqlcmd -S <server> -d <database> -N`
plus the appropriate authentication flags, such as `-E` for Windows authentication or
`--authentication-method ActiveDirectoryDefault` / `ActiveDirectoryInteractive` for Microsoft Entra).
Do not put passwords or other credentials in commands or examples; let the tool or the user supply them.

Then confirm the connection and which server and database you are connected to:

```sql
SELECT @@SERVERNAME AS ServerName, DB_NAME() AS DatabaseName, SUSER_SNAME() AS LoginName,
       SERVERPROPERTY('EngineEdition') AS EngineEdition;
```

If this returns a row, the connection is established; proceed to Step 2. If the connection attempt
fails, capture the exact error number and message and go to Step 3 (and the Pre-Connection
Troubleshooting steps above).

### Step 2: Run ConnectivityChecker

Execute the `ConnectivityChecker` query. This returns:
- Current connection details (server, database, login, auth method)
- Encryption status and TDS protocol version (not the negotiated TLS version)
- TCP listener info (SQL Server only)
- Client-address observations and endpoint verification guidance (Azure SQL only; the address alone does not identify the endpoint)

### Step 3: Error-Specific Diagnosis

If the user provides an error code (e.g., 18456, 4060, 40613):
1. Read [CommonConnectivityErrors](references/CommonConnectivityErrors.md) as a lookup; no working connection is required to consult its error table.
2. For **login errors (18456)**: On SQL Server or MI, pass the affected login as `@LoginName` to `LoginDiagnostics`. Its database-role and effective-permission results describe the connected user, not another app principal.
3. For **IP firewall rejection (40615)**: If an authorized session to `master` is available, pass the client address from the error as `@IPAddress` to `ListFirewallRules`. The diagnostic session can have a different address. Do not add a rule without explicit approval.
4. For **cannot open server/login failure (40532)**: Verify the server FQDN, login target and DNS resolution. The number alone does not establish a firewall block or a transient failure.

### Step 4: Platform-Specific Checks

Use Engine Edition to select only the checks needed for the reported symptom:

| Platform | Engine Edition | Additional Checks |
|----------|----------------|-------------------|
| **Azure SQL Database** | 5 | `ListFirewallRules`, `TestConnectivity` |
| **Azure SQL Managed Instance** | 8 | `TestConnectivity` (VNET/NSG/DNS guidance) |
| **Fabric SQL Database** | 12 | `TestConnectivity`; database/workspace access, not SQL Server login or listener diagnostics |
| **Synapse / Fabric analytics endpoint** | 6 / 11 | Verify endpoint-specific capabilities; do not apply the SQL Database or host-listener workflow |
| **SQL Server (VM/on-prem)** | 1-4 | `LoginDiagnostics`, `TestConnectivity` |

### Step 5: Generate Report

Present findings using the Report Template below. After an approved correction, repeat the
original connection attempt from the same app runtime and identity. If it reaches a new
failure stage, diagnose that stage; if a retest is unavailable, report the fix as unverified.


## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| ErrorCode | *(none)* | Specific SQL error code (e.g., 18456, 4060, 40613) to filter diagnostics and show targeted resolution guidance |
| ErrorState | *(none)* | For error 18456, the specific state number (5, 7, 8, 11, 18, 38, 40) to get targeted resolution |
| Category | *(none)* | Filter errors by category: `Network`, `TLS/Certificate`, `Authentication`, `Azure Transient`, `Resource` |
| DiagnosticLevel | `full` | Level of diagnostics: `quick` (basic connectivity check only), `full` (all sections), or `custom` (user selects which checks to run) |
| LoginName | *(current)* | Login name to diagnose (defaults to current login). Use to check another user's status |
| ShowAllLogins | `false` | Show all logins/users instead of just current login. Useful for security audits |
| IPAddress | *(auto-detected)* | Client IP to validate against firewall rules (defaults to current connection IP) |
| IncludeFirewallCheck | `true` | Whether to run firewall rule analysis (Azure SQL Database only) |
| IncludeLoginDiagnostics | `true` | Whether to run login status and permission checks |
| IncludeEncryptionCheck | `true` | Whether to verify TLS/encryption status |
| IncludeVNetRules | `true` | Whether to query Virtual Network service endpoint rules |
| Port | `1433` | Target TCP port for connectivity validation and recommendations |
| MaxResults | Query-specific | Defaults to 20 in `LoginDiagnostics` and 50 in `CommonConnectivityErrors` and `ListFirewallRules`; applies to result sets with `TOP (@MaxResults)` |
| TopRecommendations | `10` | Maximum number of platform-specific recommendations to return |

## Report Template

Present results in this format. Identify the runtime tested; mark values unavailable if the app
never established a session. Do not fill them from a different client's successful session.

```
## Connectivity Diagnostics Report
Server: {{ServerName}}
Database: {{DatabaseName}}
Platform: {{Platform}}
Date: {{current date}}

---

### Connection Status: {{Connected/Failed}}

| Property | Value |
|----------|-------|
| Auth Method | {{AuthScheme}} |
| Encryption | {{EncryptionEnabled}} |
| TDS Protocol Version | {{TDSProtocolVersion}} |
| Client IP | {{ClientIP}} |
| Server Port | {{ServerPort}} |

---

### Issues Detected

{{List issues with severity: Critical/Warning/Info}}

| Severity | Issue | Details |
|----------|-------|---------|
{{one row per issue detected}}

---

### Recommended Actions

{{Numbered list of platform-specific recommendations, ordered by priority}}

1. {{Most critical action}}
2. {{Next action}}
...

---

### Additional Resources

- Azure SQL Connectivity Checker: https://github.com/Azure/SQL-Connectivity-Checker
- Connectivity Settings: https://learn.microsoft.com/en-us/azure/azure-sql/database/connectivity-settings
- Troubleshooting Checklist: https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/connect/resolve-connectivity-errors-checklist
```

## SQL Queries

Interpret platform and error values using the documented distinctions:
[EngineEdition](https://learn.microsoft.com/sql/t-sql/functions/serverproperty-transact-sql),
[Fabric SQL database connections](https://learn.microsoft.com/fabric/database/sql/connect),
[Azure SQL connection errors](https://learn.microsoft.com/azure/azure-sql/database/troubleshoot-common-errors-issues),
[SqlClient transient and resource errors](https://learn.microsoft.com/sql/connect/ado-net/internal-retry-logic-providers-sqlclient),
and [Windows security error codes](https://learn.microsoft.com/windows/win32/com/com-error-codes-4).
Keep the complete provider message and code together; a generic provider number alone does not prove a TLS cause.

- [ConnectivityChecker](references/ConnectivityChecker.md)
- [TestConnectivity](references/TestConnectivity.md)
- [LoginDiagnostics](references/LoginDiagnostics.md)
- [ListFirewallRules](references/ListFirewallRules.md)
- [CommonConnectivityErrors](references/CommonConnectivityErrors.md)
