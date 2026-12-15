---
name: connect-to-azure-sql
description: "Use when connecting an app to Azure SQL Database: driver choice, JDBC, Go, native ODBC, OLE DB or PHP connection issues, certificate errors, pooling, or retry after 40613."
---

# Connect to Azure SQL Database

Use this workflow for a new app connection to Azure SQL Database, not Managed Instance or
Fabric. Start with the actual deployment: target database, runtime/OS, driver and version,
credential source, network location and trust store. Never ask for a password, token or full
connection string. Use `connectivity-troubleshoot` for an unexplained failure. For pool
lifecycle and connection code, follow the skill for the application's driver below.

## Select the driver

A driver speaks to SQL; an ORM or framework builds on that driver. Framework support does not
follow from driver support. Check the [Microsoft SQL driver and framework guide](https://learn.microsoft.com/sql/connect/sql-connection-libraries)
for platform/version support before choosing a package.

Read only the row for the caller's stack. Use the linked notes for failure modes; follow
their source links for installation and API syntax.

| App | Driver/provider and support boundary | Skill or troubleshooting reference |
|---|---|---|
| .NET | Microsoft `Microsoft.Data.SqlClient`; EF Core and Dapper sit above it | `connect-from-dotnet` |
| Python | Microsoft `mssql-python`; community `pyodbc` is a binding that needs a native ODBC driver. SQLAlchemy is a toolkit, not a driver | `connect-from-python` |
| Node.js / TypeScript | Community `tedious`; `mssql` is a community library with pooling that uses Tedious by default | `connect-from-typescript-and-node` |
| Java | Microsoft JDBC Driver (`mssql-jdbc`) | [Password login works; Entra cannot load a class](references/java-jdbc.md) |
| Go | Microsoft `go-mssqldb` with `database/sql` | [Startup succeeds; the first real query fails](references/go.md) |
| Native C/C++ | Microsoft ODBC Driver 18 | [The binary links; the runtime cannot load its driver](references/native-odbc.md) |
| Windows OLE DB | Microsoft OLE DB Driver for SQL Server | [An installed upgrade does not change the active provider](references/windows-oledb.md) |
| PHP | Microsoft SQLSRV and PDO_SQLSRV extensions over ODBC | [CLI connects; the web request cannot find a driver](references/php.md) |

## Build the connection

- **Target:** use the Azure logical server FQDN and user database. For Private Link, resolve the
  same logical FQDN to the private endpoint from the app network; don't substitute an IP or a
  `privatelink` hostname. Select the database at connect time, not with `USE` (40508).
- **Authentication:** for an Azure-hosted workload, prefer its managed identity, authorized as a
  least-privilege database principal. For other hosting, use a supported workload credential;
  for interactive development use a supported developer identity. Check the installed driver
  supports the intended mode or access-token flow. Don't substitute a developer CLI login or the
  deprecated Active Directory Password flow. Supply any required secret at runtime from a secret
  store. Use structured driver options or its parser/builder; keyword names and quoting vary.
- **TLS:** require encryption and certificate validation. Untrusted chain? Check the chain
  presented, intermediates, validity dates and trusted CA roots **inside the app runtime**.
  Hostname mismatch? Connect with the name covered by the certificate SAN; for a deliberate
  alias use the driver's documented expected-hostname option with the independently verified
  name. A hostname override cannot repair a missing CA. For protocol/cipher mismatch, check
  client and server TLS support. Never turn off encryption or enable `TrustServerCertificate`
  in deployed environments. [Certificate troubleshooting](https://learn.microsoft.com/troubleshoot/sql/database-engine/connect/certificate-chain-not-trusted).
- **Local preview container:** use its mapped loopback port and provisioned database; SQL auth
  works locally. Entra requires container configuration (application registration certificate,
  client ID and tenant ID) plus a database principal; `18456` alone doesn't identify the missing
  piece. For an isolated dev container with a self-signed certificate only, prefer trusting the
  local CA, or scope a trust override to that container. Never promote this setting to Azure.

## Verify the app path before diagnosing SQL

From the failing process/deployment, open with the app driver, finite login timeout and actual
workload credential. On success, run the read-only query:

```sql
SELECT DB_NAME() AS target_database, USER_NAME() AS database_user, SUSER_SNAME() AS login_name;
```

Compare the result with the intended database and principal. Where permitted,
`sys.dm_exec_connections.encrypt_option` for `@@SPID` confirms session encryption, **not**
certificate validation. Confirm the latter from the effective driver configuration.
If the app cannot connect, record the sanitized native error and SQLSTATE and check DNS, TCP,
TLS, authentication and database access in that order. A successful `sqlcmd` comparison
validates only that client's route, trust configuration and identity. Example for go-sqlcmd
(check `sqlcmd --version` and `sqlcmd '-?'` for variant-specific flags):

```bash
sqlcmd -S your-server.database.windows.net,1433 -d your-database -G -N mandatory -l 30 \
  -Q "SELECT DB_NAME(), USER_NAME()"
```

Check the effective Azure SQL connection policy if a laptop works but a deployment times out:
Proxy uses the gateway port (1433); Redirect can need additional outbound ports and routes.
Consult [connectivity architecture](https://learn.microsoft.com/azure/azure-sql/database/connectivity-architecture)
for the endpoint type and network. Do not change firewall, routing or database grants as a probe.

## Implement bounded retry from the first version

The initial connection to an auto-paused serverless database can return `40613` while it
resumes. That pattern is consistent with resume, not proof of an outage or a wrong password.
Reconfiguration and throttling also happen on active databases.

1. Retry known transient service errors (`40613`, `40197`, `40501`, `49918`-`49920`) on a new
   connection. For `10928`/`10929` read the full resource-limit message and reduce pressure.
   Don't assume every timeout, `08001`, `4060` or transport error is transient. Wrong database,
   `18456` login failure, `40615` firewall rejection and TLS validation failures need correction.
2. Start retries after about five seconds; exponentially increase delays with jitter, capped at
   60 seconds. Bound total attempts and elapsed time, including connection/command timeouts;
   honor cancellation. Choose one retry owner rather than multiplying driver and app attempts.
   SqlClient `ConnectRetry*` connection recovery isn't a general query or transaction replay policy.
3. If a read failed, discard the failed connection, then retry a replay-safe read on a fresh
   checkout. If the connection dropped at `COMMIT`, the result is **unknown**. A transaction
   makes the write atomic, not idempotent. Verify a durable operation key written in the same
   transaction on a fresh connection, or rely on an atomic, uniquely keyed deduplication
   protocol covering every effect. If neither exists, report uncertainty; don't replay the write.
4. Bound pool size per process against expected concurrent work **across all replicas** with
   headroom for other clients. Sessions are not workers; parallel requests can consume multiple
   workers. Consult current [resource limits](https://learn.microsoft.com/azure/azure-sql/database/resource-limits-vcore-single-databases)
   for the actual tier. Return connections promptly, and reuse the driver's pool, not one
   checked-out connection shared across requests.

Verify a known transient and a permanent failure separately in a controlled environment.
A healthy container proves neither cloud resume nor failover handling. See
[Azure SQL transient errors](https://learn.microsoft.com/azure/azure-sql/database/troubleshoot-common-connectivity-issues)
and [commit outcome verification](https://learn.microsoft.com/ef/core/miscellaneous/connection-resiliency#transaction-commit-failure-and-the-idempotency-issue).
