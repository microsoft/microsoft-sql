---
name: azuresql-db-sidecar
description: "Use when adding the local Azure SQL Database container to an existing docker-compose or devcontainer.json: database service, healthcheck, depends_on, app waits for the database, appdb init."
---

# The Azure SQL Database container as a sidecar (Compose / Dev Container)

Wire the container into an existing Docker Compose stack or
Dev Container as a service the app reaches by **service name** (`sqldb,1433`),
never `localhost`. Keep existing services intact; add the database, an init
one-shot that creates `appdb`, and a `depends_on` gate.

## Load-bearing facts (inlined; full detail in azuresql-db-container)

- This is the **Azure SQL Database engine** (public preview), not the SQL
  Server image `mcr.microsoft.com/mssql/server`. `SERVERPROPERTY('EngineEdition')`
  returns `5`, `SERVERPROPERTY('Edition')` returns `'SQL Azure'`, and the build
  reports as `12.0.2000.8`. If you were
  about to use the SQL Server image, stop and use this instead.
- Image: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`.
- No sign-in: the image is public on Microsoft Container Registry. There is
  nothing to sign up for and no `docker login` before `docker compose up` or
  building the Dev Container.
- Platform: the image has native `linux/amd64` and `linux/arm64` variants and
  the container runtime picks the one that matches the host, so the compose
  snippets below set no `platform:` line. On an ARM64 host the native image
  does not yet have full-text search, PolyBase Parquet or extensibility
  runtimes; those are x64 only for now.
- Required env: `ACCEPT_EULA=Y` and a complex `MSSQL_SA_PASSWORD` (8+ chars,
  upper/lower/digit/symbol). Engine listens on 1433.
- The engine does **NOT** auto-create databases on connect. You must
  `CREATE DATABASE appdb` on a **master** connection before the app connects
  with `Database=appdb`. That is what the `sqldb-init` one-shot below does.
- `USE` cannot switch databases here. Naming another database returns
  `Msg 40508`, from a user-database session and from a `master` connection
  alike, exactly as in Azure SQL Database in the cloud. A `master` connection
  is for provisioning only, not application work. Always select the target
  database in the connection string (`Database=appdb`, or `-d appdb` for
  sqlcmd).
- App connection string (single `SQL_CONNECTION_STRING` env var, service name host):
  `Server=sqldb,1433;Database=appdb;User Id=sa;Password=<sa-password>;TrustServerCertificate=true`
  (`<sa-password>` is `MSSQL_SA_PASSWORD`; the compose and Dev Container files below interpolate it)
  (house style spells it `User Id=`/`Password=`/`Database=`; `Uid=`/`Pwd=` are
  valid synonyms).
- The image does **NOT** auto-run `/docker-entrypoint-initdb.d/*.sql` (a
  Postgres/MySQL convention, not honored here). Seed in the init one-shot with
  `sqlcmd -d appdb -i seed.sql` AFTER `appdb` exists.

For anything beyond this task (vectors, deeper readiness behavior, full
connection model), see the **azuresql-db-container** skill.

## Docker Compose

Add these three pieces to your existing `compose.yaml`. Do not remove or rename
existing services; just add `sqldb`, `sqldb-init`, and a `depends_on` on the app.

```yaml
services:
  # ---- existing services stay exactly as they are ----

  sqldb:
    image: mcr.microsoft.com/mssql/azure-sql-db-server:latest
    environment:
      ACCEPT_EULA: "Y"
      MSSQL_SA_PASSWORD: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD before running Docker Compose}"
      SQLCMDPASSWORD: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD before running Docker Compose}"
    ports:
      - "127.0.0.1:1433:1433"    # optional; only to reach it from this host
    healthcheck:
      # -b: a SQL error sets the exit code, so transient startup errors
      # (e.g. Msg 913) are retried, not masked. -l 2: short login timeout.
      test: ["CMD-SHELL", "/opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -l 2 -Q \"SELECT 1\" || exit 1"]
      interval: 5s
      timeout: 10s
      retries: 30
      start_period: 30s

  # One-shot: the engine does NOT auto-create databases, so create appdb
  # (and seed it) before the app starts. Exits 0 when done.
  sqldb-init:
    image: mcr.microsoft.com/mssql/azure-sql-db-server:latest
    depends_on:
      sqldb:
        condition: service_healthy
    environment:
      SQLCMDPASSWORD: "${MSSQL_SA_PASSWORD:?Set MSSQL_SA_PASSWORD before running Docker Compose}"
    # If you have seed.sql, mount it and add: -i /seed/seed.sql on a -d appdb call.
    # volumes:
    #   - ./seed.sql:/seed/seed.sql:ro
    entrypoint: ["/bin/bash", "-c"]
    command:
      - >
        /opt/mssql-tools18/bin/sqlcmd -S sqldb -U sa -C -b
        -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"
    restart: "no"

  app:
    # ---- your existing app service ----
    depends_on:
      sqldb:
        condition: service_healthy
      sqldb-init:
        condition: service_completed_successfully
    environment:
      # Host is the SERVICE NAME sqldb, not localhost.
      SQL_CONNECTION_STRING: "Server=sqldb,1433;Database=appdb;User Id=sa;Password=${MSSQL_SA_PASSWORD};TrustServerCertificate=true"
```

Bring it up (the image is public, so no sign-in comes first):

```bash
docker compose pull   # refresh :latest, a moving tag (compose reuses a cached image otherwise)
docker compose up -d
```

`docker compose config` accepts this file, including the escaped
health check and both `depends_on` conditions, and rejects an unknown condition name. The
engine image ships `sqlcmd` at `/opt/mssql-tools18/bin/sqlcmd`, which the health check and
the init one-shot call. After `up`, the database container shows as `Running` before it is
`healthy`, and its health log begins with a failed check.

### Seeding (optional)

The image does not auto-run init SQL. To seed, uncomment the `volumes` mount in
`sqldb-init` and chain a seed call AFTER `appdb` is created:

```yaml
    command:
      - >
        /opt/mssql-tools18/bin/sqlcmd -S sqldb -U sa -C -b
        -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;" &&
        /opt/mssql-tools18/bin/sqlcmd -S sqldb -U sa -C -b
        -d appdb -i /seed/seed.sql
```

## Dev Container

Use Docker Compose as the Dev Container backend so the same `sqldb` +
`sqldb-init` services apply. In `.devcontainer/devcontainer.json`:

```jsonc
{
  "name": "app-with-azuresql",
  "dockerComposeFile": "../compose.yaml",
  "service": "app",                  // your dev/app service from compose
  "workspaceFolder": "/workspace",
  "runServices": ["sqldb", "sqldb-init"],
  "remoteEnv": {
    "SQL_CONNECTION_STRING": "Server=sqldb,1433;Database=appdb;User Id=sa;Password=${localEnv:MSSQL_SA_PASSWORD};TrustServerCertificate=true"
  }
}
```

The image is public, so nothing has to sign in on the host before "Reopen in Container".

The app container reaches the database at `sqldb,1433` over the compose network.

## Validation rules

- App host is `sqldb` (service name), never `localhost`.
- `sqldb` has a healthcheck using `sqlcmd ... -C -b -l 2`; the app gates on
  `condition: service_healthy`.
- `sqldb-init` creates `appdb` and is gated by the app via
  `condition: service_completed_successfully`.
- Neither `sqldb` nor `sqldb-init` sets a `platform:` line.
- Connection string uses `User Id=` / `Password=` / `Database=` and
  `TrustServerCertificate=true`; sqlcmd uses `-C`.
- Existing services are unchanged except for added `depends_on`.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Check it worked

- **Positive verification:** Start the application and sidecar, require one successful database round trip, and verify the sidecar uses the declared endpoint.
- **Cleanup verification:** Stop and remove both services, their owned network, and temporary configuration files.
- Report success only after both observations pass.

## Do not

- Do not use the SQL Server image `mcr.microsoft.com/mssql/server`.
- Do not point the app at `localhost`; inside compose it is the `sqldb` service.
- Do not rely on the app to create `appdb`, and do not assume the engine
  auto-creates it; the `sqldb-init` one-shot must run first.
- Do not use `USE appdb` to switch databases; every session that is not already in
  `appdb` rejects it with `Msg 40508`, a `master` connection included, exactly as in
  Azure SQL Database in the cloud. Select the target
  database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- Do not add `--platform` or a `platform:` line; the runtime selects the native image for the host.
- Do not depend on `/docker-entrypoint-initdb.d/*.sql`; it is not honored here.
- Do not add a registry sign-in before `docker compose up`; the image is public.
- Do not guard `CREATE DATABASE` with `DB_ID('appdb') IS NULL` in the init one-shot. `docker compose up` runs
  the one-shot again every time, and on a `master` connection `DB_ID('appdb')` is `NULL` even when `appdb`
  exists, so the second `up` fails with `Msg 1801`
  (`service "sqldb-init" didn't complete successfully: exit 1`) and the app does not start. Test
  `sys.databases`, as the snippet does.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [Docker Compose file reference](https://docs.docker.com/reference/compose-file/): the Compose Specification for service, healthcheck, and depends_on syntax.
- [devcontainer.json reference](https://containers.dev/implementors/json_reference/): the Dev Container metadata keys (dockerComposeFile, service, runServices, remoteEnv).

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
