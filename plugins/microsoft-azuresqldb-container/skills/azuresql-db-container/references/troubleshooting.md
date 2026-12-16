# Troubleshooting

Common failures and their fixes. Symptoms first.

## Contents

- Container won't start / exits immediately
- Password policy rejection (the container stays "Up" but nothing connects)
- Port already in use
- Image pull fails
- A feature is missing on an ARM64 host
- Msg 40508 on USE
- Cannot open database / database does not exist
- Connecting too early (Msg 913 and friends)
- Wrong image (EngineEdition is not 5)
- Stale image (missing a recent fix)

## Container won't start / exits immediately

Check the logs:

```bash
docker logs "${CONTAINER_NAME:-sqldb}"
```

A container that actually **exits** is usually a missing `ACCEPT_EULA=Y`. A weak
`MSSQL_SA_PASSWORD` does NOT exit the container: it stays `Up` while the engine
refuses to start, so read the next section before assuming the container is fine
just because `docker ps` says it is running. Correct the environment, choose an unused container name, and follow the canonical startup recipe. Keep the old container available for inspection.

## Password policy rejection (the container stays "Up" but nothing connects)

**Do not trust the container status here.** With a password that fails the policy,
the container reports `Up` while the engine inside it never starts. Every
connection then fails with a login timeout or "server is not found", which looks
like a networking problem and is not one.

The log is the source of truth:

```bash
docker logs "${CONTAINER_NAME:-sqldb}" 2>&1 | grep -i password
```

`MSSQL_SA_PASSWORD` needs 8+ characters with at least three of: upper case, lower
case, digits, symbols. Use a stronger value when creating a fresh container under a new name. Setting the variable on an existing
container has no effect.

## Port already in use

`docker run` fails binding the host port. Pick a free port with the loop:

```bash
HOST_PORT=1433; while lsof -nP -iTCP:"$HOST_PORT" -sTCP:LISTEN >/dev/null 2>&1; do HOST_PORT=$((HOST_PORT+1)); done
echo "using $HOST_PORT"
```

Then run with `-p "127.0.0.1:$HOST_PORT:1433"` and connect to `localhost,$HOST_PORT`.

## Image pull fails

The image is public. A pull needs no sign-up, no `docker login` and no secret,
so a failed pull is a network, proxy or registry-mirror problem. Check that the
name is exactly `mcr.microsoft.com/mssql/azure-sql-db-server:latest`, then pull
again:

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

The image has `linux/amd64` and `linux/arm64` variants. A "no matching manifest"
error means something asked for another platform: remove the `--platform` flag
or the `platform:` line that names it.

## A feature is missing on an ARM64 host

On ARM64 (Apple silicon, Windows on Arm, ARM64 Linux) the native image does not
yet have full-text search, PolyBase Parquet or extensibility runtimes. They are
x64 only for now. If one of them fails there, the engine is not broken. Run the
x64 image under emulation for that work:

```bash
docker run -d --name sqldb --platform linux/amd64 -e "ACCEPT_EULA=Y" \
  -e MSSQL_SA_PASSWORD -p "127.0.0.1:${HOST_PORT:-1433}:1433" \
  mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

Emulation is slower. For everything else, omit `--platform`.

## Msg 40508 on USE

`USE` cannot switch databases here. Naming another database returns
`Msg 40508`, from a user-database session and from a `master` connection alike,
exactly as in Azure SQL Database in the cloud. Always select the target database in the connection
string (`Database=appdb`, or `-d appdb` for sqlcmd). Remove any `USE` line from
seed and migration scripts. See `connection-model.md`.

## Cannot open database / database does not exist

The engine does not auto-create `appdb`. If a connection to `Database=appdb`
fails because the database does not exist, provision it on a `master`
connection first:

```bash
export MSYS_NO_PATHCONV=1
SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}" docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"
```

## Msg 1801, "Database 'appdb' already exists", on the second run

A start script, a readiness loop or a Compose init service that worked the
first time fails the second time when it guards the create with `DB_ID`:
`IF DB_ID('appdb') IS NULL CREATE DATABASE appdb;`. On a `master` connection
of this engine `DB_ID('appdb')` is `NULL` even when the database exists
(Azure SQL Database in the cloud does the same), so the create runs again.
With `-b` that is exit code 1: `docker compose up` reports
`service "sqldb-init" didn't complete successfully: exit 1` and the app does
not start, and an `until` loop around the statement never ends. Test
`sys.databases` instead, as the block above does.

## Connecting too early (Msg 913 and friends)

Errors right after `docker run` usually mean the engine is still initializing.
Use the readiness retry loop with `-b -l 2` so transient errors are retried
rather than masked. See `wait-until-ready.md`.

## Wrong image (EngineEdition is not 5)

If `SELECT SERVERPROPERTY('EngineEdition')` does not return `5`, or
`SERVERPROPERTY('Edition')` is not `'SQL Azure'`, you started the SQL Server image. Leave it intact. Follow the canonical startup recipe with a new container name and port. Migrate the application data and verify it before switching connections.

## Stale image (missing a recent fix)

The engine behaves like an older build, or a fix you expected is not present. `:latest` is a moving tag,
but `docker run` reuses the `:latest` already on disk
(Docker's default pull policy is `missing`) and never re-checks the registry. Pull the updated image:

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest

```

Start a new container using a separate name and storage. Verify the database migration before retiring the previous container. Confirm the image changed with `docker images --digests mcr.microsoft.com/mssql/azure-sql-db-server` before and after the pull.

## Do not

- Do not retry connecting without `-b -l 2`.
- Do not use `USE` to fix a "wrong database" error.
- Do not switch to `mcr.microsoft.com/mssql/server` to "make it work".
