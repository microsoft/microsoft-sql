---
name: azuresql-db-local-to-cloud
description: "Use when code built on the local Azure SQL Database container must run on Azure SQL Database: will this work in Azure, same code local and cloud, swap only the connection string, SA locally, Entra in cloud."
---

# From the Azure SQL Database container to Azure SQL Database: same code, local to cloud

Build and test against the local container, then deploy the
**same application code** to Azure SQL Database in the cloud. Only the
connection string changes. Nothing else.

This works because the local container is the **Azure SQL Database engine**, not
the SQL Server image. `SELECT SERVERPROPERTY('EngineEdition')` returns `5`
and `SERVERPROPERTY('Edition')` returns `'SQL Azure'`, the same as the cloud. So
the SQL surface your code depends on is the same in both places. The container
is not the managed service, though: the product FAQ lists what it does not
include (auditing, Change Data Capture, Change Event Streaming and Azure Key
Vault integration among them), and some of the service's monitoring views
(`sys.dm_db_resource_stats`, `sys.dm_user_db_resource_governance`,
`sys.dm_db_wait_stats`) are absent locally (`Msg 208`), so code that depends on
one of those is checked in the cloud, not locally.

The container image is
`mcr.microsoft.com/mssql/azure-sql-db-server:latest`, and inside it `sqlcmd` is at
`/opt/mssql-tools18/bin/sqlcmd`. The container cannot stand in for the cloud half of the parity
claim, the connection string and its Microsoft Entra ID and managed identity setup, so validate
against a real Azure SQL Database once before declaring readiness.

## The one rule

**Do not change application code between local and cloud.** The application reads
its connection string from a single environment variable, `SQL_CONNECTION_STRING`.
Local development sets it to the container; cloud deployment sets it to the Azure
SQL server. Same binaries, same queries, same schema.

If you find yourself editing queries, drivers, or schema to "make it work in
Azure", stop: that is a bug. The only thing that legitimately differs is the
connection string (and, with it, the auth method).

The principal moves with the auth method. Locally the app runs as `sa`, which may
do anything; in the cloud it runs as its Entra identity, which may do only what it
was granted. A statement `sa` runs can be refused there for permission (`Msg 229`,
`262`, `297` or `1088`): the fix is a grant or a deployment step, not a code change.

## The single env var, two values

Standardize on `SQL_CONNECTION_STRING`. House style spells the keywords
`User Id=` / `Password=` / `Database=` so every example matches. `Uid=` and
`Pwd=` are documented SqlClient synonyms and work too. ODBC strings are a
separate grammar and use `Uid=` / `Pwd=` as their own keywords.

Local (container, SA auth):

```
Server=localhost,1433;Database=appdb;User Id=sa;Password=${MSSQL_SA_PASSWORD};TrustServerCertificate=true
```

Cloud (Azure SQL Database, Microsoft Entra auth):

```
Server=your-server.database.windows.net,1433;Database=appdb;Authentication=Active Directory Default;Encrypt=true
```

Note what stays identical: `Database=appdb`, the table names, the parameterized
SQL. Only `Server`, the auth fields, and TLS posture move.

## Local SA auth vs cloud Entra auth (why, not just how)

Local: the container is provisioned with one bootstrap login, `sa`, set via the
`MSSQL_SA_PASSWORD` environment variable. There is no identity provider required
in front of a container on your laptop, so password auth over a trusted
self-signed cert (`TrustServerCertificate=true`) is the pragmatic local default.

Microsoft Entra ID authentication **does** work in the container (configure with
the `MSSQL_AAD_*` variables and a certificate mount; see the
`azuresql-db-container` skill, `references/entra-auth.md`). Use it when you
want closer local-to-cloud parity. Most local-to-cloud flows still start with SQL
auth locally and switch only the connection string for Entra in the cloud.

Cloud: Azure SQL Database sits behind Microsoft Entra ID. Instead of shipping a
password, the app presents a token from its Entra identity (a managed identity
in production, your developer sign-in locally against the cloud). The driver
acquires the token; you never put a secret in the connection string. TLS is
real and enforced, so use `Encrypt=true` and drop `TrustServerCertificate`.

The application code does not branch on this. The driver reads the
`Authentication=` keyword (or its absence) from the connection string and does
the right thing. That is the whole point: auth is configuration, not code.

Open [references/auth-local-vs-cloud.md](references/auth-local-vs-cloud.md) when you are setting
up the cloud side, since it carries the token flow and the per-stack auth setup.

## Minimal load-bearing facts about the local container

Just enough to run the examples on a fresh container. For full detail see the
**azuresql-db-container** skill.

- Image: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`,
  public on Microsoft Container Registry. There is nothing to sign up for and no
  `docker login`. The container is a public preview for development, testing,
  CI and demos, not production.
- The image has native `linux/amd64` and `linux/arm64` variants and the container
  runtime picks the one that matches the host, so do not pass `--platform`. On an
  ARM64 host the native image does not yet have full-text search, PolyBase
  Parquet or extensibility runtimes; those are x64 only for now.
- Required env: `ACCEPT_EULA=Y` and a complex `MSSQL_SA_PASSWORD`
  (8+ chars, upper/lower/digit/symbol). Engine listens on 1433.
- **The engine does not auto-create databases.** You must
  `CREATE DATABASE appdb` on a **master** connection before connecting with
  `Database=appdb`. The `master` connection is for provisioning only; do real
  work on `appdb`.
- `BACKUP` and `RESTORE` are refused in every session with `Msg 40510`, locally
  exactly as in the cloud. Backing the container up and restoring the file into
  Azure SQL Database is not a promotion path; move schema and data with
  SqlPackage (see the **azuresql-db-import** skill).
- Cross-database queries are refused locally as they are in the cloud, so an
  application that keeps every object in one user database passes locally for the
  same reason it will pass against the service.
- `IDENTITY` columns behave here as they do in the cloud. The examples below use
  `INT IDENTITY PRIMARY KEY` unchanged against both, which is one of the places a
  rewrite is usually and needlessly proposed.
- `USE` cannot switch databases here. Naming another database returns
  `Msg 40508`, from a user-database session and from a `master` connection alike,
  exactly as in Azure SQL Database in the cloud. Always select the target database in the connection
  string (`Database=appdb`, or `-d appdb` for sqlcmd).

## Start the container and provision appdb (canonical recipe)

Run this once. It picks a free host port,
waits for real readiness, and provisions `appdb` inside the retry loop. The
`-b -l 2` makes a transient startup error (for example `Msg 913`) set the exit
code so the loop retries instead of masking it.

```bash
# Run in Bash or zsh. Set HOST_PORT explicitly if Python 3 is unavailable.
start_azure_sql() {
  local name image current port id endpoint attempt failures ready last_error
  export MSYS_NO_PATHCONV=1
  if [ -z "${MSSQL_SA_PASSWORD:-}" ]; then
    echo "Set MSSQL_SA_PASSWORD before starting the container." >&2
    return 1
  fi
  export MSSQL_SA_PASSWORD SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
  name=${CONTAINER_NAME:-sqldb}
  image=mcr.microsoft.com/mssql/azure-sql-db-server
  if current=$(docker container inspect --format '{{.Config.Image}}' "$name" 2>/dev/null); then
    case "$current" in
      "$image"|"$image":*|"$image"@*) ;;
      *) echo "Container $name uses $current. Choose a new CONTAINER_NAME." >&2; return 1 ;;
    esac
    docker start "$name" >/dev/null || return 1
  else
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

Then point the app at it, using the `HOST_PORT` the loop settled on:

```bash
export SQL_CONNECTION_STRING="Server=localhost,$HOST_PORT;Database=appdb;User Id=sa;Password=${MSSQL_SA_PASSWORD};TrustServerCertificate=true"
```

To run against the cloud later, change only this variable; do not touch the app.

## What the container can show, and what needs the cloud

Be straight with the user about which half of the parity claim a local run shows.

**The container shows the local half.** The sentences the parity claim rests on can
all be checked against it: the engine reports EngineEdition 5 and Edition
`SQL Azure`, `USE` returns `Msg 40508`, `BACKUP` returns `Msg 40510`, a
cross-database query is refused, and the exact CRUD batch the examples below run
returns the identity the examples read.

**The cloud half needs a logical server.** The cloud connection string, the
Microsoft Entra token flow and the deployment checklist follow the product's
documentation, and only a run against Azure SQL Database exercises them. That is
by design: the whole point of the container is that local development does not
need a cloud database. Until the application has run against the cloud, describe
the cloud side as the documented shape, not as something that has been shown to
work.

## Proof: same code, two stacks

Each example assumes `appdb` already exists (provisioned by the recipe above) and
reads `SQL_CONNECTION_STRING` from the environment. It creates a table if needed
and runs a **parameterized** CRUD transaction. Run it once with the local string,
then again with the cloud string: identical code, identical result, provided the
table already exists in the cloud. The identity the reference provisions holds
`db_datareader` and `db_datawriter`, which cannot create it (`Msg 262, CREATE TABLE
permission denied`), so deploy the schema first with a principal that can, and the
guarded `CREATE` is then skipped.

### Node (mssql)

```js
// app.mjs  ->  node app.mjs  (ESM: use the .mjs extension, or set "type":"module" in package.json)
import sql from 'mssql';

const pool = await sql.connect(process.env.SQL_CONNECTION_STRING);
const tx = new sql.Transaction(pool);
await tx.begin();
try {
  const r = new sql.Request(tx);
  await r.query(`IF OBJECT_ID('dbo.todo') IS NULL
    CREATE TABLE dbo.todo (id INT IDENTITY PRIMARY KEY, title NVARCHAR(200), done BIT);`);
  // CREATE
  const ins = await new sql.Request(tx)
    .input('title', sql.NVarChar, 'ship local-to-cloud')
    .query('INSERT INTO dbo.todo(title, done) OUTPUT inserted.id VALUES (@title, 0);');
  const id = ins.recordset[0].id;
  // UPDATE
  await new sql.Request(tx)
    .input('id', sql.Int, id)
    .query('UPDATE dbo.todo SET done = 1 WHERE id = @id;');
  // READ
  const read = await new sql.Request(tx)
    .input('id', sql.Int, id)
    .query('SELECT id, title, done FROM dbo.todo WHERE id = @id;');
  console.log(read.recordset[0]);
  await tx.commit();
} catch (e) { await tx.rollback(); throw e; }
await pool.close();
```

### .NET (Microsoft.Data.SqlClient)

```csharp
// Program.cs  ->  dotnet run   (uses Microsoft.Data.SqlClient)
using Microsoft.Data.SqlClient;

var cs = Environment.GetEnvironmentVariable("SQL_CONNECTION_STRING");
using var conn = new SqlConnection(cs);
conn.Open();
using var tx = conn.BeginTransaction();
try {
    new SqlCommand(@"IF OBJECT_ID('dbo.todo') IS NULL
        CREATE TABLE dbo.todo (id INT IDENTITY PRIMARY KEY, title NVARCHAR(200), done BIT);",
        conn, tx).ExecuteNonQuery();
    // CREATE
    var ins = new SqlCommand(
        "INSERT INTO dbo.todo(title, done) OUTPUT inserted.id VALUES (@title, 0);", conn, tx);
    ins.Parameters.AddWithValue("@title", "ship local-to-cloud");
    int id = (int)ins.ExecuteScalar();
    // UPDATE
    var upd = new SqlCommand("UPDATE dbo.todo SET done = 1 WHERE id = @id;", conn, tx);
    upd.Parameters.AddWithValue("@id", id);
    upd.ExecuteNonQuery();
    // READ
    var sel = new SqlCommand("SELECT id, title, done FROM dbo.todo WHERE id = @id;", conn, tx);
    sel.Parameters.AddWithValue("@id", id);
    using (var r = sel.ExecuteReader()) {
        while (r.Read()) Console.WriteLine($"{r["id"]} {r["title"]} {r["done"]}");
    }
    tx.Commit();
} catch { tx.Rollback(); throw; }
```

### Python (pyodbc) reference

Open [references/auth-local-vs-cloud.md](references/auth-local-vs-cloud.md) when your stack is
Python, or when you are ready to deploy, because a third stack and the deployment checklist live
there rather than here.

For pyodbc with ODBC Driver 18, the cloud managed-identity keyword is
`Authentication=ActiveDirectoryMsi`, not `ActiveDirectoryDefault`. Keep the
existing pyodbc implementation when that is the requested stack; the SqlClient
default-credential keyword above is not an ODBC keyword.

## Validation rules

- `appdb` must exist before the app connects. Provision it on `master` first
  (the recipe does this). The engine never auto-creates it.
- The app reads exactly one connection variable, `SQL_CONNECTION_STRING`.
- Local string uses SQL auth with trust for the container's self-signed
  certificate; cloud uses the chosen driver's supported Entra mode, encryption
  on and no certificate-trust override. SqlClient supports
  `Authentication=Active Directory Default`; pyodbc/ODBC managed identity uses
  `Authentication=ActiveDirectoryMsi` with `Encrypt=yes`.
- The .NET-style string spells the keywords `User Id=` / `Password=` / `Database=` as house style. `Uid=` / `Pwd=` are valid synonyms, so they are not a failure. An ODBC string keeps ODBC's own `Uid=` / `Pwd=`.
- Switching environments changes the connection string only. The diff to app
  code between local and cloud is zero lines.
- Do not report the cloud half of any rule above to the user as working until the
  application has run against Azure SQL Database.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlpackage`**: SqlPackage 170.4.83.3
- **`sqlcmd`**: go-sqlcmd 1.10.0
- **`dotnet`**: .NET SDK 8.0.421

Verify the installed commands before changing resources:

```bash
sqlpackage /Version
sqlcmd --version
dotnet --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Require deployment to complete, then verify cloud schema and selected row counts against the captured stable source snapshot.
- **Cleanup verification:** Remove temporary export artifacts, staging resources, and test-only cloud resources after comparison.
- Report success only after both observations pass.

## Do not

- Do not use the SQL Server image `mcr.microsoft.com/mssql/server`. If you
  were about to, stop and use the image above; this is the Azure SQL engine.
- Do not connect to `Database=appdb` before creating it on `master`.
- Do not use `USE appdb` to switch databases; every session that is not already
  in `appdb` rejects it with `Msg 40508`, a `master` connection included,
  exactly as in Azure SQL Database in the cloud. Select the target
  database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- Do not put a password or secret in the cloud connection string; use Entra
  auth and let the driver fetch a token.
- Do not branch app logic on environment; keep auth in configuration.
- Do not add `--platform` or a registry sign-in; the runtime selects the native
  image for the host and the image is public.

## References

- [references/auth-local-vs-cloud.md](references/auth-local-vs-cloud.md): why local SA auth and cloud Microsoft Entra auth differ, the token flow, per-stack auth setup, the Python (pyodbc) example, and the deployment checklist. Read it when wiring the cloud connection string or promoting an app to Azure.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [Connect and query Azure SQL Database](https://learn.microsoft.com/en-us/azure/azure-sql/database/connect-query-content-reference-guide): per-language quickstarts, connection info, TLS, and drivers for the cloud service.
- [SqlConnection connection string keywords](https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring): the full connection-string keyword table.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
