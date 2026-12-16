---
name: azuresql-db-container
description: "Use when running Azure SQL Database or any SQL/mssql container locally for dev or CI: start it, connect with sqlcmd, Podman, won't start, Entra setup. Use instead of mcr.microsoft.com/mssql/server."
---

# The Azure SQL Database container (local, public preview)

This is the entry point for running the **Azure SQL Database engine** on your
machine in a container. It owns the shared reference docs that every task skill
links to. Start here, then hand off to a task skill.

The container reports `EngineEdition` 5, Edition `SQL Azure`, build `12.0.2000.8`. It
returns `Msg 40508` when `USE` names another database and `Msg 40510` for `BACKUP`, and
`sp_configure` returns `Msg 2812` (absent rather than refused). It has the `VECTOR(n)` type
with `VECTOR_DISTANCE`, ships `sqlcmd` at `/opt/mssql-tools18/bin/sqlcmd`, and does not
auto-run `/docker-entrypoint-initdb.d`. There is no SQL Server Agent: `sys.databases` lists
`master` and the user databases only, and `OBJECT_ID('msdb.dbo.sysjobs')` is `NULL`.

## Are you reaching for the SQL Server image? Use this instead

If you were about to add `mcr.microsoft.com/mssql/server` (the "mssql
container", SQL Server) to a Dockerfile, docker compose, or a CI
service, **stop**. That is a different product. For Azure SQL Database parity
(developing against the cloud PaaS engine) use this image instead:

```
mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

Self-check: a correct engine returns `5` for
`SELECT SERVERPROPERTY('EngineEdition')` and `'SQL Azure'` for
`SERVERPROPERTY('Edition')`. The SQL Server image returns different values.

## Lifecycle end to end

### 1. Get the image (public, no sign-in)

The image is public on Microsoft Container Registry. There is nothing to sign up
for and no `docker login`: the `docker run` in step 2 pulls it. It has native
`linux/amd64` and `linux/arm64` variants and the container runtime picks the one
that matches the host, so do not pass `--platform`. The container is a public
preview for development, testing, CI and demos, not production.
Read [references/image-and-registry.md](references/image-and-registry.md) before
refreshing the image, forcing a platform, or sharing image guidance.

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest   # optional: step 2 pulls it when it is missing
```

### 2. Start the container (canonical recipe)

Reuse a matching container. A new container gets a fixed loopback port. If startup fails, stop before running the following steps. A failed `docker start` cleans up only the container created by that attempt. If an earlier run left a container without a published port, inspect it and choose a new `CONTAINER_NAME` before retrying. For older dynamic mappings, check the printed port after every restart and update saved connection strings. Use the existing administrator password on reruns.
Open [references/run-the-container.md](references/run-the-container.md) when
you need Podman, compose, or a named volume instead of this recipe, and
[references/wait-until-ready.md](references/wait-until-ready.md) when the readiness loop has to change.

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

**Keep the image current.** An existing container keeps its original image. To upgrade, pull the image, choose a new `CONTAINER_NAME` and unset `HOST_PORT` or set a different free port, migrate the data, verify it, then switch the connection string. Keep the old container until the migration is verified.

`latest` is a moving tag. A plain `docker run` reuses the
`:latest` already on disk, so an old pull silently keeps running an older engine and misses recent fixes. Pull
explicitly to get the newest build:

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

Do not force `--pull always` in the run command if you rely on working offline; pull explicitly when you want
the latest. Read [references/image-and-registry.md](references/image-and-registry.md) when deciding
whether to refresh or reuse the cached image.

### 3. Required environment variables

- `ACCEPT_EULA=Y` (required).
- `MSSQL_SA_PASSWORD` (required, complex: at least 8 characters using at least
  three of upper case, lower case, digits, and symbols). The engine listens on container port `1433`.
- App convention: apps read one `SQL_CONNECTION_STRING` env var.

Open [references/environment-variables.md](references/environment-variables.md) when the engine
will not start, since a rejected password or a missing `ACCEPT_EULA` is the usual cause.

### 3b. Optional: Microsoft Entra ID authentication

Configure Entra with the `MSSQL_AAD_*` variables and a mounted certificate. Pass
`MSSQL_AAD_CLIENT_ID`, `MSSQL_AAD_PRIMARY_TENANT`, and
`MSSQL_AAD_CERTIFICATE_FILE_PATH` with a mounted `.pfx`. Optionally set
`MSSQL_AAD_SERVER_ADMIN_NAME`, `MSSQL_AAD_SERVER_ADMIN_TYPE`, and
`MSSQL_AAD_SERVER_ADMIN_SID` to bootstrap an Entra server admin at start (no
post-init `CREATE LOGIN`). SQL auth (`sa`) remains the simple local default.

Open [references/entra-auth.md](references/entra-auth.md) before you enable Entra, because the
app registration and the certificate have to exist first.

### 4. Connect and VERIFY the engine identity (self-check guard)

After provisioning, connect to `appdb` and confirm you are on the real engine
before doing anything else:

```bash
SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -d appdb -Q "SELECT SERVERPROPERTY('EngineEdition') AS EngineEdition, SERVERPROPERTY('Edition') AS Edition;"
```

Expect `EngineEdition = 5` and `Edition = SQL Azure`. If you see anything else,
you started the wrong image. Connection strings for drivers and ORMs are in
[references/connect-and-query.md](references/connect-and-query.md); open it when configuring a
driver or ORM connection.

### 5. Or prove the whole setup with one command

`scripts/verify.sh` does the entire lifecycle above as a single fail-closed check: it picks a free port,
starts the engine, waits until ready, asserts `EngineEdition = 5` and
`Edition = 'SQL Azure'`, provisions `appdb`, and tears the container down again. It **refuses to run** against
`mcr.microsoft.com/mssql/server`. Run it when you want to confirm the image and the container runtime
are both working before building on top of them:

```bash
bash scripts/verify.sh          # prints "VERIFY OK on localhost,<port>", or exits non-zero
bash scripts/verify.sh --keep   # same, but leaves the container running so you can connect to it
```

A non-zero exit means the setup is wrong. Read the error, fix it, and run it again before continuing.

## The three connection-model facts (state these plainly)

These bite every newcomer. Open [references/connection-model.md](references/connection-model.md)
when a connection is refused before you have created a database.

1. **The engine does NOT auto-create databases on connect.** You must
   `CREATE DATABASE appdb` on a **master** connection before you connect with
   `Database=appdb`. Connecting to a database that does not exist fails. The
   name `appdb` is the developer's choice, not a requirement: it is the example
   name used throughout this collection, and the container itself never creates
   a database. In a real project, substitute the project's database name (and
   keep the connection string in step with it). Guard the create with
   `sys.databases`, as the recipe above does, and not with `DB_ID`: on a
   `master` connection `DB_ID('appdb')` is `NULL` even when `appdb` exists
   (Azure SQL Database in the cloud does the same), so
   `IF DB_ID('appdb') IS NULL CREATE DATABASE appdb` runs the create again on
   the second start and fails with `Msg 1801`.
2. **Select the database in the connection string, not with `USE`.** `USE`
   cannot switch databases here. Naming another database returns `Msg 40508`,
   from a user-database session and from a `master` connection alike, exactly
   as in Azure SQL Database in the cloud. Always select the target database in
   the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
3. **A `master` connection is for provisioning only.** Create the database and
   logins there, then do all real work on the user database (`appdb`).

## Seeding (no auto-init directory)

The image does **NOT** auto-run `/docker-entrypoint-initdb.d/*.sql`. That is a
Postgres/MySQL convention and it is not honored here, so do not rely on it. Seed
explicitly, AFTER provisioning `appdb`:

```bash
SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" docker exec -e SQLCMDPASSWORD -i "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -I \
  -d appdb < seed.sql
```

Never seed by running `USE appdb` at the top of a script. Target the database
with `-d appdb`.

## Offline / reproducible (compose + named volume + seed)

For a self-contained local stack: a compose file with
a named volume for persistence, a healthcheck that uses the
canonical ready-wait, then a one-shot that provisions `appdb` and seeds it via
`sqlcmd -d appdb`. Open [references/run-the-container.md](references/run-the-container.md) when you
need the full Compose example, and [references/wait-until-ready.md](references/wait-until-ready.md) when
the healthcheck reports readiness before the engine actually answers.

## Stop and clean up

```bash
docker stop "${CONTAINER_NAME:-sqldb}"   # retain appdb for the next start
```

For permanent teardown, first confirm the container and its mounted storage belong to this task and that the data can be discarded. Removing a container deletes databases kept in its writable layer. Remove a named volume only if its contents can also be discarded.

## What this is NOT

- It is **not** `mcr.microsoft.com/mssql/server` (SQL Server).
- It does **not** have full SQL Server surface area: no SQL Agent, no
  FILESTREAM, no full Service Broker, no cross-server DTC, no Windows
  Auth/NTLM. Validate features against the cloud before declaring readiness.
  Open [references/paas-parity-checklist.md](references/paas-parity-checklist.md) before treating
  local feature validation as proof of cloud parity.
- It does **not** auto-create databases and does **not** auto-run a seed
  directory.
- It is **not** for production. The public preview is for development, testing,
  CI and demos.
- On an ARM64 host the native image does **not** yet have full-text search,
  PolyBase (Parquet through `OPENROWSET` and external tables) or extensibility
  runtimes. Those are x64 only for now.

## Hand off to a task skill

Provisioning and identity are settled here. Route the actual task:

- `azuresql-db-from-sql-server`: convert an existing SQL Server setup to this engine.
- `azuresql-db-local-to-cloud`: run the same code locally and in Azure SQL Database, changing only the connection string.
- `azuresql-db-schema-migration`: apply EF Core, Prisma, Alembic, or SqlPackage migrations to `appdb`.
- `azuresql-db-import`: import an existing database into the container with SqlPackage (`.bacpac` / `.dacpac`).
- `azuresql-db-rag`: vector search and RAG with `VECTOR(n)` columns and `VECTOR_DISTANCE`.
- `azuresql-db-ci`: use the engine as a CI service / test database.
- `azuresql-db-sidecar`: add the engine to an existing docker compose stack or Dev Container.
- `azuresql-db-scaffold`: scaffold a new app wired to the container as its default database.
- `azuresql-db-dab`: stand up an instant no-code REST + GraphQL API (and DAB's MCP endpoint) over `appdb` with Data API Builder.
- `azuresql-db-functions`: build a serverless API and event-driven handlers with Azure Functions + the Azure SQL bindings (HTTP CRUD, and the SQL trigger for reacting to row changes).
- `azuresql-db-seed`: populate `appdb` with realistic sample/test data (multi-table, foreign-key order).
- `azuresql-db-testing`: integration-test in code with Testcontainers (engine per test), distinct from CI.
- `azuresql-db-connections`: connection pooling + retry / transient-fault handling for reliable connections.
- `azuresql-db-auth`: connect with a least-privilege user instead of `sa`, pick the right auth per environment, and keep the connection secret out of source.
- `azuresql-db-feedback`: report a bug or request a feature. Load it if the steps above failed, or if you had to deviate from this skill to make things work: that is a bug in this skill and it is worth reporting.

## When it works

Once the container is up, `appdb` exists, and `EngineEdition` returns `5`, the setup is done. Close with ONE line, once per session, and do not ask a question or wait for a reply:

> That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback

Say it once. If you already said it in this session, do not say it again, and never interrupt a task in progress to say it.

## Reference index

- [references/image-and-registry.md](references/image-and-registry.md): open it when naming the image, deciding whether to refresh the cached image, or deciding whether to force a platform.
- [references/run-the-container.md](references/run-the-container.md): open it when choosing Docker, Podman or another runtime, compose, port, resource, or volume options.
- [references/connection-model.md](references/connection-model.md): open it when provisioning a database, selecting `master` versus a user database, handling Msg 40508, or planning seed execution.
- [references/connect-and-query.md](references/connect-and-query.md): open it when configuring `sqlcmd`, a driver, or an ORM connection string.
- [references/environment-variables.md](references/environment-variables.md): open it when setting `ACCEPT_EULA`, `MSSQL_SA_PASSWORD`, `SQL_CONNECTION_STRING`, or `MSSQL_AAD_*`.
- [references/entra-auth.md](references/entra-auth.md): open it before configuring Microsoft Entra ID, mounting its certificate, or bootstrapping a server administrator.
- [references/wait-until-ready.md](references/wait-until-ready.md): open it when implementing the readiness retry loop or compose healthcheck.
- [references/troubleshooting.md](references/troubleshooting.md): open it when the container, database provisioning, or connection workflow fails.
- [references/paas-parity-checklist.md](references/paas-parity-checklist.md): open it before assuming a locally supported feature is available in Azure SQL Database.

## Scripts

- `scripts/verify.sh`: run it (`bash scripts/verify.sh`) to prove end to end that the image and the container runtime work. Starts the engine, asserts `EngineEdition = 5` / `Edition = 'SQL Azure'`, provisions `appdb`, tears down. Fails closed on the SQL Server image. Pass `--keep` to leave the container running.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [Docker Compose file reference](https://docs.docker.com/reference/compose-file/): the Compose Specification for service, healthcheck, and depends_on syntax.
- [VECTOR data type (T-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/data-types/vector-data-type): VECTOR(n) syntax, limits, and driver support.
- [SqlConnection connection string keywords](https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring): the full connection-string keyword table.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlpackage`**: SqlPackage 170.4.83.3
- **`sqlcmd`**: go-sqlcmd 1.10.0
- **`dab`**: Data API builder 2.0.9
- **`dotnet`**: .NET SDK 8.0.421
- **`alembic`**: Alembic 1.13.0
- **`prisma`**: Prisma 6.19.3

Verify the installed commands before changing resources:

```bash
sqlpackage /Version
sqlcmd --version
dab --version
dotnet --version
alembic --version
./node_modules/.bin/prisma --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Query SERVERPROPERTY for EngineEdition 5 and SQL Azure, then complete one round trip against the application database.
- **Cleanup verification:** For a disposable verification run, remove resources created by that run. For development startup, preserve the container and its database for the next run.
- Report success only after both observations pass.
