---
name: azuresql-db-connections
description: "Use when hardening an app's data layer: connections drop or time out under load, add pooling and retry with backoff for transient faults, Max Pool Size. Also covers the local Azure SQL Database container."
---

# Reliable connections on the Azure SQL Database container (pooling + retry)

Make the app's database connections reliable with **connection pooling** and **retry /
transient-fault handling**. This is the **Azure SQL engine** (public preview), not the SQL
Server image.

## Why do this locally (local-to-cloud parity)

The local container rarely drops a connection, so it is tempting to skip pooling and retry. Do
not. **Azure SQL Database in the cloud throttles and drops connections** during failovers,
scaling, and load; a client with no retry surfaces those as hard errors. Build pooling and
retry now, against the local container, and the **same code survives in the cloud** with no
rewrite. For the full promote-to-cloud story see the **azuresql-db-local-to-cloud** skill.

Verify identity once running: `SELECT SERVERPROPERTY('EngineEdition')` returns **5** and
`SERVERPROPERTY('Edition')` returns **'SQL Azure'**. For full engine detail see the
**azuresql-db-container** skill.

The container does not carry the throttling telemetry the cloud does, so do not write a local
diagnostic against it. `sys.dm_db_resource_stats` and `sys.dm_user_db_resource_governance` are
**absent from this engine**: `OBJECT_ID` returns `NULL` for both, and a query against either
does not run at all here. Their absence is not evidence that the cloud does not throttle. It is
the reason the retry policy below has to be built without being able to provoke the fault
locally.

## The engine and the connection contract

- Image: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`, public on Microsoft
  Container Registry. There is nothing to sign up for and no `docker login`. The image has
  native `linux/amd64` and `linux/arm64` variants and the container runtime picks the one that
  matches the host, so do not pass `--platform` (Docker) or add `platform:` (compose).
- Do **NOT** use `mcr.microsoft.com/mssql/server` (the SQL Server image).
- Required env: `ACCEPT_EULA=Y` and a complex, caller-supplied `MSSQL_SA_PASSWORD`. The
  engine listens on 1433.
- The engine does **NOT** auto-create databases. `CREATE DATABASE appdb` on a **master**
  connection first. Do not `USE` to switch databases: naming another database returns
  `Msg 40508`, from a user-database session and from a `master` connection alike. Select the
  database in the connection string (`Database=appdb`).
- Apps read **one** env var, `SQL_CONNECTION_STRING`, in the chosen driver's native syntax.
  Keep encryption on. Only an isolated local container with a self-signed certificate may need
  `TrustServerCertificate=true` (sqlcmd `-C`); never copy this override to Azure.

## Start the container and provision appdb

Use only for a new local fixture with the user’s approval. Choose `CONTAINER_NAME` (default `sqldb`) and a free `HOST_PORT`, or let Python 3 select the port. The mapping survives restarts. If the name is already in use, inspect the existing container before continuing.

```bash
# Run in Bash or zsh. Set HOST_PORT explicitly if Python 3 is unavailable.
start_azure_sql() {
  local name image port id endpoint attempt failures ready last_error
  export MSYS_NO_PATHCONV=1
  if [ -z "${MSSQL_SA_PASSWORD:-}" ]; then
    echo "Set MSSQL_SA_PASSWORD before starting the container." >&2
    return 1
  fi
  export MSSQL_SA_PASSWORD SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
  name=${CONTAINER_NAME:-sqldb}
  image=mcr.microsoft.com/mssql/azure-sql-db-server
  # A name conflict fails at create. Never start or remove an existing fixture.
  port=${HOST_PORT:-}
  if [ -z "$port" ]; then
    port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])') || return 1
  fi
  id=$(docker create --name "$name" -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD \
    -p "127.0.0.1:${port}:1433" "${image}:latest") || return 1
  if ! docker start "$id" >/dev/null; then
    # Only this newly created container belongs to this attempt.
    docker rm "$id" >/dev/null
    echo "Start failed. Check the port or unset HOST_PORT before retrying." >&2
    return 1
  fi
  endpoint=$(docker port "$name" 1433/tcp) || return 1
  case "$endpoint" in
    127.0.0.1:*) ;;
    *) echo "Check the port mapping for $name before connecting." >&2; return 1 ;;
  esac
  port=${endpoint#127.0.0.1:}
  case "$port" in ''|*[!0-9]*) echo "Expected one loopback port." >&2; return 1 ;; esac
  failures=0
  ready=false
  for ((attempt=1; attempt<=60; attempt++)); do
    if [ "$(docker inspect --format '{{.State.Running}}' "$name")" != true ]; then
      echo "Container $name stopped. Check its logs." >&2
      return 1
    fi
    if last_error=$(docker exec -e SQLCMDPASSWORD "$name" /opt/mssql-tools18/bin/sqlcmd \
        -S localhost -U sa -d master -C -b -l 2 -t 10 \
        -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;" 2>&1); then
      ready=true
      break
    fi
    case "$last_error" in
      *"Login failed"*) failures=$((failures+1)); if [ "$failures" -ge 5 ]; then break; fi ;;
      *) failures=0 ;;
    esac
    sleep 2
  done
  if [ "$ready" != true ]; then
    printf '%s\n' "$last_error" >&2
    return 1
  fi
  export HOST_PORT="$port"
  echo "ready on localhost,$HOST_PORT"
}
start_azure_sql
```

The fixture creates `appdb`, not an application account. As the fixture administrator,
provision the login in `master` using your secret provisioning tool (template only):

```sql
CREATE LOGIN [app_reader] WITH PASSWORD = '<separate-generated-secret>';
```

Open a **new connection to `appdb`** as the fixture administrator and map the login:

```sql
CREATE USER [app_reader] FOR LOGIN [app_reader];
```

Grant only the permissions the
example needs (for example, `GRANT SELECT ON OBJECT::dbo.widgets TO [app_reader]` after
the table exists). Do not use `sa` or its password in application configuration.
Set the mapped host port and the application login's secret in this driver-specific template:

```
Server=localhost,<HOST_PORT>;Database=appdb;User Id=app_reader;Password=<app-reader-secret>;Encrypt=true;TrustServerCertificate=true
```

From the app connection, verify `SELECT DB_NAME(), USER_NAME()` returns `appdb` and `app_reader`
before testing pooling or retry.

## Pooling: reuse connections, do not reopen per query

- Keep pooling **on** (it is on by default in most drivers) and let one pool serve the app.
- Set a **bounded** `Max Pool Size` (default 100 in .NET) so a spike cannot open unlimited
  connections. Size it to real concurrency, not a guess.
- Consider a small minimum only for sustained workloads; idle connections may prevent serverless auto-pause.
- One connection string means one pool. Do not build strings dynamically per request (each
  distinct string is a separate pool) and do not open a fresh, unpooled connection per call.
- Always close/dispose connections (or use `using` / `with` / context managers) so they return
  to the pool instead of leaking.

## Retry: only for transient faults, with backoff

Retry only a transient fault: throttling, a brief failover, a dropped idle connection. In Azure
SQL these arrive as specific error numbers: 40501 throttling, 40613 database unavailable,
49918/49919/49920 busy, 10928/10929 resource pressure and 40197 service error. The presence
of an error in `sys.messages` does not classify it. A timeout, SQLSTATE `08001`, `233` or
`4060` alone is not enough: inspect the native error, database, identity and failure stage.

- Retry **only** transient errors. Retrying a non-transient error (login failure 18456, syntax
  error, constraint violation, permission denied) just fails slower and hides the real bug.
- Use **exponential backoff** with a cap and a small jitter, and a bounded attempt count (for
  example 5 attempts). Do not hammer a throttled server.
- **Non-idempotent writes:** loss of the acknowledgement at `COMMIT` leaves the outcome unknown.
  A transaction, `MERGE`, or EF execution strategy alone cannot prevent duplicate effects. Persist
  a unique operation key atomically with every effect and verify the outcome on a fresh connection;
  otherwise stop and reconcile instead of replaying. Retry a read on a fresh checkout, never on a
  known-broken connection.
- Prefer a framework retry policy over hand-rolled loops where one exists (EF Core
  `EnableRetryOnFailure` for .NET). Hand-roll only for raw drivers.

## Per-stack

Open only the section for your stack in [pooling and retry examples](references/retry-snippets.md):

- **.NET** (`Microsoft.Data.SqlClient`): bound `MaxPoolSize` with the connection-string builder;
  EF Core `EnableRetryOnFailure` is a separate execution strategy.
- **Node** (`mssql` / tedious): pool config (`max` / `min` / `idleTimeoutMillis`) and a
  transient-error retry wrapper.
- **Python** (`pyodbc`): fresh logical connections per read attempt, with ODBC driver-manager
  pooling where available, bounded concurrent checkouts and `tenacity` for transient faults.

Keep the single `SQL_CONNECTION_STRING` contract: pooling and retry are tuned in code and in
driver-specific keywords, not by inventing new env vars.

## Validation rules

- Retry fires **only** on transient errors; non-transient errors (auth, syntax, constraint)
  surface immediately.
- Retry uses bounded attempts with exponential backoff. A lost commit acknowledgement does not
  trigger an unverified second write.
- Pool size or concurrent checkouts are bounded. Return each logical connection after use rather
  than keeping broken connections or creating an unpooled physical connection per request.
- One connection string / one pool; the app still reads a single `SQL_CONNECTION_STRING`.
- Runs against the engine image with `EngineEdition` 5; appdb was created on a master
  connection before the app connected.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

For the local fixture, check `docker info` before starting; the readiness probe uses the
image's ODBC `sqlcmd`, not a host installation. Check `sqlcmd --version` (go-sqlcmd 1.10.0
or later) only if using that host client. Check `dotnet --version` (.NET SDK 8.0.421 or
later) only for the .NET path.

## Check it worked

- **Positive verification:** Exercise a genuine transient connection fault and confirm the operation succeeds within the configured attempt and pool bounds.
- **Cleanup verification:** Dispose cursors and logical connections. Confirm checked-out counts
  return to baseline; an idle physical connection in a warm pool is not a leak. Leave existing
  containers and databases untouched. Before removing a fixture you created, confirm its identity,
  data retention needs and the user's approval.
- Report success only after both observations pass.

## Do not

- Do not retry non-transient errors (auth, syntax, constraint); they will just fail slower.
- Do not replay an uncertain write without an atomic idempotency or outcome-verification protocol.
- Do not set an unbounded pool; do not open a new connection per query instead of pooling.
- Do not invent extra env vars; keep the single `SQL_CONNECTION_STRING` contract.
- Do not write a local throttling diagnostic against `sys.dm_db_resource_stats` or `sys.dm_user_db_resource_governance`; neither view exists on this engine.
- Do not use the `mcr.microsoft.com/mssql/server` SQL Server image, and do not add a registry
  sign-in or `--platform` for the image above.

## References

- [references/retry-snippets.md](references/retry-snippets.md): open the section for your stack when implementing pooling and transient-only retry for .NET, Node, or Python.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [SQL Server connection pooling (ADO.NET)](https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling): how pooling works and the tuning keywords.
- [EF Core connection resiliency](https://learn.microsoft.com/en-us/ef/core/miscellaneous/connection-resiliency): `EnableRetryOnFailure` and execution strategies.
- [SqlConnection connection string keywords](https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring): the full keyword table including pooling and retry.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
