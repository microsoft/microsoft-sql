---
name: azuresql-db-import
description: "Use when loading an existing database into the local Azure SQL Database container: import a bacpac from prod, deploy a dacpac, bring my real schema and data local with SqlPackage."
---

# The Azure SQL Database container: import a database

Bring an existing database INTO the local container from a
`.bacpac` (schema + data) or `.dacpac` (schema only) using SqlPackage. The image does not ship
SqlPackage, so it runs on the host.

## What this is (load-bearing facts)

This is the **Azure SQL Database engine** running locally (public preview):
`SELECT SERVERPROPERTY('EngineEdition')` returns **5** and `Edition` returns
**'SQL Azure'**. It is **NOT** the SQL Server image
`mcr.microsoft.com/mssql/server`. If you were about to use that SQL Server image, stop
and use this instead.

- Image: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`,
  public on Microsoft Container Registry. There is nothing to sign up for and no
  `docker login`. The container is for development, testing, CI and demos, not
  production.
- The image has native `linux/amd64` and `linux/arm64` variants and the container
  runtime picks the one that matches the host, so do not pass `--platform`. On an
  ARM64 host the native image does not yet have full-text search, PolyBase
  Parquet or extensibility runtimes; those are x64 only for now.
- SqlPackage `/Action:Import` can create a missing target database when the
  authenticated user has create-database permissions. Pre-creation is optional.
  If the target already exists, it must contain no user-defined schema objects.
- Leave `/p:DatabaseEdition` and `/p:DatabaseServiceObjective` unset for the
  container. These select Azure service tiers, not whether Import creates the
  database. Use the container's defaults instead.
- **There is no restore path.** `BACKUP` and `RESTORE` are refused in every
  session with `Msg 40510`, exactly as in Azure SQL Database in the cloud, so a
  `.bak` file is not a way in no matter where it is copied. SqlPackage with a
  bacpac or dacpac is the import path, which is what the rest of this skill does.
- `USE` cannot switch databases here. Naming another database returns
  `Msg 40508`, from a user-database session and from a `master` connection alike,
  exactly as in Azure SQL Database in the cloud. `master` is for provisioning
  only, not application work. Always select the target database in the connection
  string (`Database=appdb`, or `-d appdb` for sqlcmd).

For full container detail (start recipe, connection model, readiness), see the
**azuresql-db-container** skill. The minimum you need is inlined below.

## The three steps

1. Have a running container and credentials with permission to create the target
   database, or an existing empty target with appropriate import permissions.
2. Run SqlPackage `/Action:Import` targeting the new or empty user database.
3. Validate what landed (PaaS restrictions may drop some objects).

This is the import path for the public preview container. Always validate the result.

## Step 0: start the container and wait for readiness

Reuse the canonical start recipe. It picks a free host port
and waits for readiness on master with a retry loop.
It does not need to create the target database before import.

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
        -Q "SELECT 1;" 2>&1); then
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

If the container is already running, reuse it and check readiness on master.
To pre-create the target explicitly, optionally run:

```bash
: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD to the password used by the running container}"
export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -d master \
  -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"
```

> Pre-creation is not required: SqlPackage can create `appdb` during import.
> If `appdb` already exists, it must contain no user-defined schema objects.
> Check existence through `sys.databases` on master; `DB_ID('appdb')` can return
> NULL for a different database on Azure SQL Database.

## Step 1: import with SqlPackage

Point `/TargetConnectionString` at the intended database (`Database=appdb`),
even when it does not exist yet.
Use the canonical connection string shape: `User Id=`/`Password=`/`Database=`,
`TrustServerCertificate=true`.

SqlPackage reads arguments from a regular response file. The file briefly contains
the password, so use a local temporary directory that enforces Unix permissions.
The subshell restricts access to the current user and removes the file on exit.

Schema + data (`.bacpac`):

```bash
(
  set +x
  umask 077
  args=$(mktemp) || exit 1
  trap 'rm -f "$args"' EXIT
  trap 'exit 1' HUP INT TERM
  printf '%s\n' \
    '/Action:Import' \
    '/SourceFile:"./mydatabase.bacpac"' \
    "/TargetConnectionString:\"Server=localhost,$HOST_PORT;Database=appdb;User Id=sa;Password=$MSSQL_SA_PASSWORD;TrustServerCertificate=true\"" > "$args" || exit 1
  sqlpackage @"$args"
)
```

Schema only (`.dacpac`) uses `/Action:Publish`, not Import:

```bash
(
  set +x
  umask 077
  args=$(mktemp) || exit 1
  trap 'rm -f "$args"' EXIT
  trap 'exit 1' HUP INT TERM
  printf '%s\n' \
    '/Action:Publish' \
    '/SourceFile:"./myschema.dacpac"' \
    "/TargetConnectionString:\"Server=localhost,$HOST_PORT;Database=appdb;User Id=sa;Password=$MSSQL_SA_PASSWORD;TrustServerCertificate=true\"" > "$args" || exit 1
  sqlpackage @"$args"
)
```

If SqlPackage is not installed locally, see [references/sqlpackage-import.md](references/sqlpackage-import.md) for
install options and a container-based fallback.

## Step 2: validate

Confirm the engine identity and spot-check that objects landed:

```bash
docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -d appdb \
  -Q "SELECT SERVERPROPERTY('EngineEdition') AS EngineEdition; SELECT COUNT(*) AS Tables FROM sys.tables;"
```

`EngineEdition` must be `5`. Then verify row counts on a few key tables against
the source.

## What may not transfer (PaaS restrictions)

This engine is Azure SQL Database (Engine Edition 5), so SQL Server features
that Azure SQL DB does not support will fail or be skipped on import:

- Cross-database three-part-name references and most cross-DB queries.
- `USE <db>` in scripts: naming another database returns `Msg 40508` from every
  session, a `master` connection included. Select the
  target database in the connection string (`Database=appdb`, or `-d appdb`).
- Server-scoped objects: SQL Agent jobs, server-level logins/linked servers,
  filestream, certain CLR and filegroup/physical-file settings.
- Instance-level `DATABASE_DEFAULT` collation assumptions and unsupported
  compatibility-level features.

Read SqlPackage output for skipped/blocking items. See
[references/sqlpackage-import.md](references/sqlpackage-import.md) for the common error patterns and fixes.

## Validation rules

- Before import, the target either does not exist and the authenticated user can
  create it, or it exists and contains no user-defined schema objects.
- `/TargetConnectionString` sets `Database=appdb` (never the literal `master`).
- After import, `SERVERPROPERTY('EngineEdition')` on the target is `5`.
- Use `.bacpac` for schema + data via `/Action:Import`; `.dacpac` for schema via
  `/Action:Publish`.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlpackage`**: SqlPackage 170.4.83.3, or 170.5.96 or later for a BACPAC with a vector index
- **`sqlcmd`**: go-sqlcmd 1.10.0

Verify the installed commands before changing resources:

```bash
sqlpackage /Version
sqlcmd --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Require the import command to exit zero, then verify the target database, expected tables, and source-bound row counts.
- **Cleanup verification:** Remove the imported test database and any temporary package copy after verification.
- Report success only after both observations pass.

## Do not

- Do not use the `mcr.microsoft.com/mssql/server` SQL Server image.
- Do not reach for `RESTORE DATABASE ... FROM DISK`; it is refused with `Msg 40510` and copying the `.bak` into the container does not change that.
- Do not import into `master`; name the intended user database as the target.
- Do not put `USE appdb` in any pre/post script; select the DB in the connection
  string instead.
- Do not rely on `/docker-entrypoint-initdb.d/*.sql` auto-seeding; it is NOT
  honored by this image.
- Do not add `--platform` or a registry sign-in; the runtime selects the native
  image for the host and the image is public.
- Do not treat a clean `docker run` as "ready"; check master inside the retry loop.

## References

- [references/sqlpackage-import.md](references/sqlpackage-import.md): read it when SqlPackage is missing, an import fails, or you need installation, flag, and container-fallback details.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [SqlPackage import](https://learn.microsoft.com/en-us/sql/tools/sqlpackage/sqlpackage-import): Import and Publish parameters for .bacpac/.dacpac.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
