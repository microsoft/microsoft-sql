---
name: azuresql-db-testing
description: "Use when integration tests start the Azure SQL Database container from code with Testcontainers: xUnit, Jest or pytest with a real database, per-test fixture. For CI pipelines, use `azuresql-db-ci`."
---

# Integration tests on the Azure SQL Database container with Testcontainers

Write integration tests that start a **real Azure SQL Database container** (public preview)
from code, provision `appdb`, run the test against it, and tear the container
down. This is the **Azure SQL engine**, not the SQL Server image.

This skill is about tests that manage their own engine lifecycle in-process
(Testcontainers). It is DISTINCT from **azuresql-db-ci**, which wires the same engine
into a CI pipeline as a service container via workflow YAML. If the goal is a CI job
rather than in-code test setup, use **azuresql-db-ci** instead.

The image ships the `/opt/mssql-tools18/bin` tools, so a wait strategy can run `sqlcmd` inside
the container.

## Use the right image (interception point)

- USE this engine image:
  `mcr.microsoft.com/mssql/azure-sql-db-server:latest`
- Do **NOT** use the Testcontainers `MsSql` preset / `MsSqlContainer` module, which
  pulls `mcr.microsoft.com/mssql/server` (the SQL Server image). Start the engine image
  above from a **generic container** instead.
- Verify identity once running: `SELECT SERVERPROPERTY('EngineEdition')` returns **5**,
  `SERVERPROPERTY('Edition')` returns **'SQL Azure'**.
- The image has native `linux/amd64` and `linux/arm64` variants and the container runtime
  picks the one that matches the host, so do not pass `--platform` or set a platform on the
  container in test code. On an ARM64 host the native image does not yet have full-text
  search, PolyBase Parquet or extensibility runtimes; those are x64 only for now.

For full engine detail (readiness, vectors, troubleshooting) see the **azuresql-db-container** skill.

## The image is public: Testcontainers pulls it without a sign-in

The image is public on Microsoft Container Registry. There is nothing to sign up for and no
`docker login`, on a workstation or in CI, so Testcontainers can pull the image with no
registry credentials. A pull before the test run is optional:

```bash
docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest   # optional warm pull
```

`latest` is a moving tag, and the same `docker pull` refreshes the copy on disk. Do not add
registry authentication to the test code or a `docker login` step before the tests.

## Four facts that bite every test setup

1. **The container is NOT ready when it starts.** The engine needs seconds to come up.
   You MUST attach a wait strategy so the test does not connect before the engine answers.
   Use a `SELECT 1` command wait, as every recipe here does: early connections hit
   transient errors, so a listening port is not yet an engine that answers queries.
   Do not `sleep` a fixed amount.
2. **The engine does NOT auto-create databases.** After the wait passes, run
   `CREATE DATABASE appdb` on a **master** connection before any test connects with
   `Database=appdb`. Testcontainers gives you a container, not a database.
3. **`USE` cannot switch databases here.** Naming another database returns `Msg 40508`,
   from a user-database session and from a `master` connection alike, exactly as in Azure
   SQL Database in the cloud. Always select the target database in the connection string
   (`Database=appdb`, or `-d appdb` for sqlcmd). A `master` connection is for provisioning only.
4. **Map the port; do not assume 1433 on the host.** Testcontainers binds container port
   1433 to a random free host port. Read the mapped host port back and build the
   connection string from it, so parallel suites do not collide.

## The lifecycle every recipe follows

1. Build a generic container from the engine image with `ACCEPT_EULA=Y` and a complex
   `MSSQL_SA_PASSWORD` (read from the environment, never a literal in test code; at least 8 characters using
   at least three of upper case, lower case, digits, and symbols). Expose container port
   1433. Set no image platform; the container runtime picks the variant that matches the host.
2. Attach a **wait-for-ready** strategy so `Start` returns only once the engine answers.
3. Provision `appdb` on a master connection (a `SELECT 1` plus
   `IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;`).
4. Build the connection string from the mapped host port and hand it to the test:
   `Server=localhost,<mappedPort>;Database=appdb;User Id=sa;Password=<sa-password>;TrustServerCertificate=true`.
   House style spells the keywords `User Id=` / `Password=` / `Database=`; `Uid=` / `Pwd=` are
   documented SqlClient synonyms and work too. The command-line equivalent of
   `TrustServerCertificate=true` is `-C`, as on the command line the
   **azuresql-db-container** skill carries.
5. **Dispose** the container when the fixture/suite ends so nothing leaks.

Scope the container to the level you need: one per test suite/class for speed, or one per
test for full isolation. Per-language recipes (wait strategy, appdb provisioning, connection
string, dispose) live in
[references/testcontainers-snippets.md](references/testcontainers-snippets.md); open it once you
know which language the tests are in:

- .NET: Testcontainers for .NET + an xUnit `IAsyncLifetime` fixture.
- Node / TypeScript: `testcontainers` + a Jest `globalSetup` / `globalTeardown`.
- Python: `testcontainers` + a pytest fixture.
- Java: Testcontainers + a JUnit 5 `@Container`.

## Vectors (if the code under test uses embeddings)

Native `VECTOR(n)` column type and `VECTOR_DISTANCE('cosine', a, b)`. Insert with
`CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))` where **n is a LITERAL, never a bind
parameter** (a parameter dimension fails with "Incorrect syntax near '@P3'").

## Validation rules

- The container is started from the engine image, never the Testcontainers `MsSql` preset
  or `mcr.microsoft.com/mssql/server`.
- A wait-for-ready strategy is attached; the test never connects before the engine answers,
  and there is no fixed `sleep`.
- `appdb` is created on a master connection BEFORE any test connects with `Database=appdb`.
- The connection string is built from the mapped host port; strings use
  `User Id=`/`Password=`/`Database=` and `TrustServerCertificate=true`.
- The container is disposed when the fixture or suite ends.
- `EngineEdition` is 5 against the running container.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`dotnet`**: .NET SDK 8.0.421

Verify the installed commands before changing resources:

```bash
dotnet --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Run the selected test suite and require isolated databases, exact expected rows, and zero test failures.
- **Cleanup verification:** Close connections and remove every test-owned container, network, database, and temporary file.
- Report success only after both observations pass.

## Do not

- Do not use the Testcontainers `MsSql` preset image `mcr.microsoft.com/mssql/server`; start
  the Azure SQL engine image via a generic container.
- Do not skip the wait-for-ready strategy; the engine is not ready when the container starts.
- Do not assume `appdb` exists; provision it on a master connection first.
- Do not hardcode host port 1433; read the mapped port and build the string from it.
- Do not use `USE appdb` to switch databases; put it in the connection string.
- Do not add registry authentication or a container platform setting; the image is public and
  the runtime selects the native image for the host.
- Do not pass the vector dimension as a bind parameter.

## References

- [references/testcontainers-snippets.md](references/testcontainers-snippets.md): open the recipe for your test stack when implementing the wait-for-ready strategy, `appdb` provisioning, mapped-port connection string, and disposal.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [Testcontainers](https://testcontainers.com/): the multi-language library for ephemeral test containers.
- [SqlConnection connection string keywords](https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring): the full keyword table.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
