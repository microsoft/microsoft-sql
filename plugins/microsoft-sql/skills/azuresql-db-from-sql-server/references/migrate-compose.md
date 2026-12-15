# Migrate docker-compose: SQL Server image to the Azure SQL Database container

Before/after for a `docker-compose.yml` that used the SQL Server image.

Set `MSSQL_SA_PASSWORD` and the complete `SQL_CONNECTION_STRING` in the caller
environment using the same unique credential. The Before value targets
`Database=master`; the After value targets `Database=appdb`.

## Before (SQL Server image)

```yaml
services:
  db:
    image: mcr.microsoft.com/mssql/server:2022-latest
    environment:
      ACCEPT_EULA: "Y"
      MSSQL_SA_PASSWORD: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD to a unique development secret}"
    ports:
      - "127.0.0.1:${HOST_PORT:?Set HOST_PORT to a free local port}:1433"
  app:
    build: ./app
    environment:
      SQL_CONNECTION_STRING: "${SQL_CONNECTION_STRING:?Set SQL_CONNECTION_STRING for the source database}"
    depends_on:
      - db
```

Problems carried over from the SQL Server image:

- Wrong image (different engine; `EngineEdition` is not 5).
- App connects to `master`; the Azure engine will not auto-create a user DB and
  `master` is for provisioning only.
- No readiness wait; the engine is not ready when the container starts.

## After (Azure SQL Database container)

```yaml
services:
  db:
    image: mcr.microsoft.com/mssql/azure-sql-db-server:latest
    environment:
      ACCEPT_EULA: "Y"
      MSSQL_SA_PASSWORD: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD to a unique development secret}"
    ports:
      - "127.0.0.1:${HOST_PORT:?Set HOST_PORT to a free local port}:1433"
    healthcheck:
      test: ["CMD-SHELL", "SQLCMDPASSWORD=\"$$MSSQL_SA_PASSWORD\" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -l 2 -Q \"SELECT 1\""]
      interval: 5s
      timeout: 5s
      retries: 30
  provision:
    image: mcr.microsoft.com/mssql/azure-sql-db-server:latest
    depends_on:
      db:
        condition: service_healthy
    environment:
      MSSQL_SA_PASSWORD: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD to a unique development secret}"
    entrypoint: ["/bin/sh", "-c", "SQLCMDPASSWORD=\"$$MSSQL_SA_PASSWORD\" exec /opt/mssql-tools18/bin/sqlcmd -S db,1433 -U sa -C -b -Q \"IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;\""]
  app:
    build: ./app
    environment:
      SQL_CONNECTION_STRING: "${SQL_CONNECTION_STRING:?Set SQL_CONNECTION_STRING for appdb}"
    depends_on:
      provision:
        condition: service_completed_successfully
```

## What changed and why

1. **Image** rewritten to the container image. It is public on Microsoft
   Container Registry: there is nothing to sign up for and no `docker login`.
2. **No `platform:` line.** The image has native `linux/amd64` and `linux/arm64`
   variants and the container runtime picks the one that matches the host. If
   the old file set `platform: linux/amd64`, remove it. Forcing it on an ARM64
   host is only for the features the native ARM64 image does not have yet
   (full-text search, PolyBase Parquet, extensibility runtimes).
3. **Healthcheck** uses `sqlcmd -C -b -l 2` so a SQL error sets the exit code and
   transient startup errors (e.g. `Msg 913`) are retried, not masked.
4. **`provision` one-shot service** runs `CREATE DATABASE appdb` on a master
   connection before the app starts. The engine does not auto-create databases.
   The create is guarded with `sys.databases`, not
   with the SQL Server habit `IF DB_ID('appdb') IS NULL`: on a `master`
   connection of this engine `DB_ID('appdb')` is `NULL` even when `appdb`
   exists, so that guard fails the second `docker compose up` with `Msg 1801`.
5. **App connection string** re-pointed from `Database=master` to
   `Database=appdb`. Supply the complete value through `SQL_CONNECTION_STRING`
   from the caller environment and enable `TrustServerCertificate` for local use.

## Seeding

The image does not auto-run `/docker-entrypoint-initdb.d/*.sql`. To seed, extend
the `provision` service to run your script after creating the database, for
example mount `seed.sql` and append `-i /seed.sql -d appdb`, or run it
separately after `appdb` exists:

```bash
docker compose run --rm --entrypoint /bin/sh provision \
  -c 'SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" exec /opt/mssql-tools18/bin/sqlcmd -S db,1433 -U sa -C -d appdb -i /seed.sql'
```

## SQL Server-only features to remove first

Before migrating, strip any SQL Server Agent jobs, FILESTREAM/FileTable, full
Service Broker, cross-server distributed transactions, and Windows Auth from the
schema and app config. See `sql-server-vs-azure-feature-matrix.md` for replacements.
