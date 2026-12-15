---
name: azuresql-db-ci
description: "Use when CI (GitHub Actions, Azure Pipelines, GitLab) runs integration tests against the Azure SQL Database container as a service: health check, database creation. For Testcontainers, use `azuresql-db-testing`."
---

# The Azure SQL Database container in CI

Run integration tests against the **Azure SQL Database engine** (public preview) as a CI
service container. This is the local Azure SQL engine, not the SQL Server image
`mcr.microsoft.com/mssql/server`. `SELECT SERVERPROPERTY('EngineEdition')` returns **5** and
`SERVERPROPERTY('Edition')` returns **'SQL Azure'**. If a workflow was about to use the SQL Server image, stop and use this image instead.

For the full readiness loop, connection model, vectors, seeding, and image detail, load the
**azuresql-db-container** skill.

## Load-bearing facts (inlined)

- **Image:** `mcr.microsoft.com/mssql/azure-sql-db-server:latest`.
  The image is public on Microsoft Container Registry. There is nothing to sign up for and no
  `docker login`: a workflow needs no registry secret and no `credentials:` block for this image.
- **Platform:** the image has native `linux/amd64` and `linux/arm64` variants and the container
  runtime picks the one that matches the runner, so do not pass `--platform`, on a hosted or a
  self-hosted runner, x64 or ARM64. On an ARM64 host the native image does not yet have
  full-text search, PolyBase Parquet or extensibility runtimes; those are x64 only for now.
- **Required env:** `ACCEPT_EULA=Y` and a complex `MSSQL_SA_PASSWORD` (8+ chars, upper/lower/digit/
  symbol), kept in a secret. Engine listens on 1433.
- **Provision appdb first.** The engine does **NOT** auto-create databases on connect. You must
  `CREATE DATABASE appdb` on a **master** connection before anything connects with `Database=appdb`.
- **Select the database in the connection string, not with `USE`.** `USE` cannot switch databases
  here. Naming another database returns `Msg 40508`, from a user-database session and from a
  `master` connection alike, exactly as in Azure SQL Database in the cloud. Always select the
  target database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- **master is for provisioning only.** Tests run against the user database `appdb`, never master.
- **No auto-seed.** The image does **NOT** run `/docker-entrypoint-initdb.d/*.sql` (that is a
  Postgres/MySQL convention, not honored here). Seed by running `sqlcmd -d appdb -i seed.sql` after
  provisioning appdb.

## Connection string (standard)

```
Server=localhost,1433;Database=appdb;User Id=sa;Password=<MSSQL_SA_PASSWORD>;TrustServerCertificate=true
```

Spell the keywords `User Id=` / `Password=` / `Database=`. That is house style, so every example
in this collection reads the same way. `Uid=` and `Pwd=` are documented SqlClient synonyms and
work too. For sqlcmd use `-C` to trust the
self-signed cert. The app reads this from a single `SQL_CONNECTION_STRING` env var. Tests target
`appdb`, not master.

## GitHub Actions (canonical)

The service container starts the engine. Its **health check runs sqlcmd inside the container**, so
the runner needs no client tools. A separate step provisions `appdb` via `docker exec` before tests.

```yaml
name: integration
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    services:
      sqldb:
        image: mcr.microsoft.com/mssql/azure-sql-db-server:latest
        env:
          ACCEPT_EULA: "Y"
          MSSQL_SA_PASSWORD: ${{ secrets.MSSQL_SA_PASSWORD }}
          SQLCMDPASSWORD: ${{ secrets.MSSQL_SA_PASSWORD }}
        ports:
          - 1433:1433
        # Health check runs INSIDE the container; -b makes a SQL error set the exit
        # code so transient startup errors (e.g. Msg 913) are retried, not masked.
        options: >-
          --health-cmd "/opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b -l 2 -Q \"SELECT 1\""
          --health-interval 5s
          --health-timeout 3s
          --health-retries 20
          --health-start-period 30s
    steps:
      - uses: actions/checkout@v7

      # The engine does NOT auto-create databases. Provision appdb on master first,
      # via docker exec into the service container (runner needs no sqlcmd).
      - name: Provision appdb
        run: |
          CID=$(docker ps --filter "ancestor=mcr.microsoft.com/mssql/azure-sql-db-server:latest" --format '{{.ID}}')
          docker exec "$CID" /opt/mssql-tools18/bin/sqlcmd \
            -S localhost -U sa -C -b \
            -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"

      # Optional: seed appdb (no auto-seed). Copy the file in, then run it against appdb.
      - name: Seed appdb
        run: |
          CID=$(docker ps --filter "ancestor=mcr.microsoft.com/mssql/azure-sql-db-server:latest" --format '{{.ID}}')
          docker cp seed.sql "$CID:/tmp/seed.sql"
          docker exec "$CID" /opt/mssql-tools18/bin/sqlcmd \
            -S localhost -U sa -C -b -d appdb -i /tmp/seed.sql

      - name: Run integration tests
        run: |
          # Tests connect to the USER database appdb, NOT master.
          npm ci && npm run test:integration
        env:
          SQL_CONNECTION_STRING: "Server=localhost,1433;Database=appdb;User Id=sa;Password=${{ secrets.MSSQL_SA_PASSWORD }};TrustServerCertificate=true"
```

### Why these choices

- **No `credentials:` block.** The image is public on Microsoft Container Registry, so the
  service pulls it with no registry secret and no `docker login` step.
- **`--health-cmd` with `-l 2 -b`** waits for true readiness. `docker run` returning does not mean
  the engine is ready; `-b` retries transient SQL startup errors instead of masking them. The job
  blocks on health before steps run.
- **Provision step, not auto-create.** appdb must exist before tests open `Database=appdb`.
- **Test connection targets appdb.** master is for provisioning only.

## Required secrets

| Secret | Purpose |
| --- | --- |
| `MSSQL_SA_PASSWORD` | sa password for the engine; complex, 8+ chars |

No registry secret is needed: the image is public on Microsoft Container Registry.

## Adapting to other CI

- **Azure Pipelines:** the simplest form is one Bash task. Run the **canonical start
  recipe** below (it provisions appdb in the ready-wait loop) in it:
  ```yaml
  - bash: |
      # Run the canonical start recipe below in this task.
    env:
      MSSQL_SA_PASSWORD: $(MSSQL_SA_PASSWORD)
  ```
  Then run tests with `SQL_CONNECTION_STRING` pointed at appdb.
- **GitLab CI:** use a `services:` entry for the image,
  set `ACCEPT_EULA`, and map a masked `MSSQL_SA_PASSWORD_UI` variable to both
  `MSSQL_SA_PASSWORD` and `SQLCMDPASSWORD`, then provision appdb in a `before_script` with `docker
  exec` (or a sqlcmd container) before tests.

### Canonical start recipe (self-hosted / non-service runners)

Free port, ready-wait, provision appdb in one shape:

```bash
set -eu
set +x
export MSYS_NO_PATHCONV=1
export MSSQL_SA_PASSWORD SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Map the CI secret into this step}"
name=$(docker create -e ACCEPT_EULA=Y -e MSSQL_SA_PASSWORD \
  -p 127.0.0.1::1433 mcr.microsoft.com/mssql/azure-sql-db-server:latest)
trap 'docker rm -f "$name" >/dev/null' EXIT
docker start "$name" >/dev/null
endpoint=$(docker port "$name" 1433/tcp)
export HOST_PORT="${endpoint##*:}"
failures=0
ready=false
for ((attempt=1; attempt<=60; attempt++)); do
  if [ "$(docker inspect --format '{{.State.Running}}' "$name")" != true ]; then
    echo "Container $name stopped. Check its logs." >&2
    exit 1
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
  exit 1
fi
echo "ready on localhost,$HOST_PORT"
# Run tests here, in this shell, before EXIT removes the job's container.
# For a separate GitHub Actions test step, publish the port and ID and hand off cleanup:
if [ -n "${GITHUB_ENV:-}" ]; then
  printf 'HOST_PORT=%s\nSQL_CONTAINER_ID=%s\n' "$HOST_PORT" "$name" >> "$GITHUB_ENV"
  trap - EXIT
fi
```

For separate steps, add an `if: always()` cleanup step that runs
`[ -z "${SQL_CONTAINER_ID:-}" ] || docker rm -f "$SQL_CONTAINER_ID"` on this runner.


## Validation rules

- The pull uses no `credentials:` block, no `docker login` step and no registry secret; the image is public.
- `ACCEPT_EULA=Y` and a complex `MSSQL_SA_PASSWORD` (from a secret) are set on the service.
- The health check runs sqlcmd **inside** the container with `-C -b -l 2`.
- A provisioning step creates `appdb` on master **before** any test connects.
- The test `SQL_CONNECTION_STRING` has `Database=appdb`, not master. It spells the login keywords `User Id=` / `Password=` as house style; `Uid=` / `Pwd=` are valid synonyms, so they are not a failure.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlcmd`**: go-sqlcmd 1.10.0

Verify the installed commands before changing resources:

```bash
sqlcmd --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Require the workflow test command to exit zero and the readiness query to return the expected engine and application database.
- **Cleanup verification:** Require the service container, temporary database files, and workflow-owned network to be removed after the job.
- Report success only after both observations pass.

## Do not

- Do not use the SQL Server image `mcr.microsoft.com/mssql/server`; use the Azure SQL DB image.
- Do not connect with `Database=appdb` before provisioning appdb on master; the engine will not
  auto-create it.
- Do not use `USE appdb` to switch databases; every session that is not already in
  `appdb` rejects it with `Msg 40508`, a `master` connection included, exactly as in
  Azure SQL Database in the cloud. Select the target
  database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- Do not run tests against master; master is for provisioning only.
- Do not rely on `/docker-entrypoint-initdb.d/*.sql`; it is not honored. Seed with `sqlcmd -d appdb -i`.
- Do not require sqlcmd on the runner; the health check and provisioning run inside the container.
- Do not add `--platform`; the runtime selects the native image for the runner, x64 or ARM64.
- Do not add a `credentials:` block, a `docker login` step or registry secrets for this image; it is public.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [GitHub Actions service containers](https://docs.github.com/en/actions/use-cases-and-examples/using-containerized-services/about-service-containers): how service containers and health options work in a workflow.
- [GitHub workflow JSON schema](https://json.schemastore.org/github-workflow.json): the authoritative schema for workflow YAML.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
