---
name: azuresql-db-seed
description: "Use when the local Azure SQL Database container needs sample data: seed the database, test or fake data, fixtures, realistic rows across related tables, bulk load a CSV for development."
---

# Seed the dev database on the Azure SQL Database container

Fill an existing **appdb** with realistic sample data so the app has something to render, query,
and test against. This is the **Azure SQL engine** (public preview), not the SQL Server image.

Use this skill for populating data. For bootstrapping a whole new app use **azuresql-db-scaffold**;
for restoring an existing `.bacpac` use **azuresql-db-import**.

## Engine facts that shape seeding

- USE this engine image:
  `mcr.microsoft.com/mssql/azure-sql-db-server:latest`.
  Do **NOT** use `mcr.microsoft.com/mssql/server` (the SQL Server image).
- The image is public on Microsoft Container Registry. There is nothing to sign up for and no
  `docker login`.
- Verify identity: `SELECT SERVERPROPERTY('EngineEdition')` returns **5** and
  `SERVERPROPERTY('Edition')` returns **'SQL Azure'**; the build reports as `12.0.2000.8`.
- Required env when starting the container: `ACCEPT_EULA=Y` and a complex `MSSQL_SA_PASSWORD`
  (exported in your shell; the commands below read `$MSSQL_SA_PASSWORD`, never a literal). The engine
  listens on **1433**.
- The image has native `linux/amd64` and `linux/arm64` variants and the container runtime picks
  the one that matches the host, so do not pass `--platform` to `docker run`.
- The engine does **NOT** auto-create databases. You must `CREATE DATABASE appdb` on a **master**
  connection before you seed anything.
- Do **NOT** use `USE appdb` to switch databases. Naming another database in `USE` returns
  `Msg 40508`, from a user-database session and from a `master` connection alike. Always select
  the target database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- Apps read one env var, `SQL_CONNECTION_STRING`. Strings use `User Id=` / `Password=` /
  `Database=` and `TrustServerCertificate=true`. sqlcmd uses `-C` to trust the self-signed cert.

## Step 1: provision appdb (always, before any seed)

Seeding into a database that does not exist fails. Create appdb on a **master** connection first:

```bash
export MSYS_NO_PATHCONV=1
SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"
```

Keep the test on `sys.databases`. `IF DB_ID(N'appdb') IS NULL` does not work here: on a `master`
connection `DB_ID` returns NULL for a database that exists, so the next run tries to create appdb
again and stops with `Msg 1801`.

If the container is not running yet, start it and provision appdb using the canonical start recipe
in the **azuresql-db-container** skill, then come back here.

## Step 2: insert in foreign-key order (parents before children)

Referential integrity is enforced for `INSERT`. A child row whose foreign key points at a parent
that does not exist yet fails with `Msg 547` (conflict with the FOREIGN KEY constraint). So insert in
dependency order: parents first, then the rows that reference them. A `bcp` load is different: it
checks no foreign key unless asked to (Step 4).

For a simple `dbo.author` -> `dbo.book` model that means: insert authors, capture their ids, then
insert books that reference those author ids. Open [references/seed-snippets.md](references/seed-snippets.md) when
you need copyable T-SQL for a model with more than two tables.

Rules of thumb:

- Walk the dependency graph top-down: a table with no outgoing foreign keys is a parent, insert it
  first. Repeat until every table is seeded.
- Never disable constraints just to load out of order. Fix the order instead.
- Keep seed scripts idempotent (guard with `IF NOT EXISTS` or `MERGE`, or `DELETE` children then
  parents before re-inserting) so re-running does not duplicate rows or leave orphans.

## Step 3: generate N rows for volume (set-based)

To create realistic volume (hundreds or thousands of rows) do it set-based with a numbers/tally
approach rather than a row-by-row loop. A tally derived from system views produces a sequence you
join against to fan out rows in a single statement. Open [references/seed-snippets.md](references/seed-snippets.md) when
you want the runnable version, which generates 1000 rows. Wrap large inserts in an explicit
transaction so a mid-load failure rolls back cleanly.

## Step 4: pick your recipe

Open [references/seed-snippets.md](references/seed-snippets.md) once you know your data source and
stack and need the matching runnable recipe:

- **T-SQL**: multi-table seed in FK order (`dbo.author` -> `dbo.book`) run via
  `docker exec -i "${CONTAINER_NAME:-sqldb}" ... -d appdb -i seed.sql`, plus the set-based "generate 1000 rows" example.
- **Bulk load**: `bcp` for local CSV files, and `BULK INSERT` from Azure Blob Storage (the engine does not read local files: local `BULK INSERT` and `OPENROWSET(BULK ...)` fail with `Msg 12713`, Azure-parity).
- **Node**: `@faker-js/faker` generating rows, inserted with the `mssql` driver using parameters.
- **Python**: `Faker` generating rows, inserted with `pyodbc` (ODBC Driver 18) using parameters.

`bcp` streams the file over the connection, so it loads a local CSV that
`BULK INSERT` cannot reach. Copy the file in, then load it (`-u` trusts the
container's self-signed certificate, `-F 2` skips the header row):

```bash
set +x
export MSYS_NO_PATHCONV=1
docker cp authors.csv "${CONTAINER_NAME:-sqldb}":/tmp/authors.csv
printf '%s\n' "$MSSQL_SA_PASSWORD" | docker exec -i "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/bcp dbo.author_stage in /tmp/authors.csv \
  -S localhost -U sa -d appdb -u -c -t ',' -F 2
```

The staging table and the follow-up insert into the real table are in
[references/seed-snippets.md](references/seed-snippets.md); read it when the CSV
columns do not line up with the target table.

**`bcp` does not check a foreign key unless it is told to.** Loaded straight into
a table that has one, child rows go in before their parents, and a row whose
parent does not exist is loaded with no error and exit code 0. The constraint is
left untrusted (`sys.foreign_keys.is_not_trusted = 1`) after any such load, even
one whose rows were all fine. Either add `-h CHECK_CONSTRAINTS`, which checks
during the load (a bad row then fails it with error 547 and exit code 1, and
nothing of that batch is loaded), or load a staging table and `INSERT ... SELECT`
from it, which is checked like any insert.

What else a seed script has to get right with `bcp` and `sqlcmd` on this image:

- Neither `bcp` nor `sqlcmd` is on the `PATH` in the container. Call
  `/opt/mssql-tools18/bin/bcp`.
- Without `-t ','` the load fails with `Unexpected EOF encountered in BCP
  data-file`: the default field separator is a tab.
- It reads a file that is inside the container. It cannot read standard input
  (`in /dev/stdin` fails the same way) or a path on the host, so `docker cp` the
  file in first.
- A file copied in with `docker cp` belongs to root, and commands run with
  `docker exec` run as the engine's user, `mssql`. `bcp` can read the copy, but
  `docker exec "${CONTAINER_NAME:-sqldb}" rm /tmp/authors.csv` fails with `Operation not permitted`,
  and so does writing to that path from inside the container. Remove the copy
  as root, `docker exec -u 0 "${CONTAINER_NAME:-sqldb}" rm -f /tmp/authors.csv`, and do not let a
  failed clean-up fail a load that worked.
- A header line that does not fit the column types is rejected with a cast
  error, but the other rows load and the exit code is 0. Pass `-F 2`, and do not
  take exit code 0 as proof that every row arrived: count the rows.
- A CSV saved with Windows line ends (CRLF) loads with exit code 0 and leaves a
  carriage return at the end of every value in the last column. For such a file
  pass `-r '\r\n'` (or `-r 0x0d0a`).
- A second load of the same file fails on the primary key with exit code 1. To
  run again, delete the rows first, children before parents. `TRUNCATE TABLE` on
  a table that a foreign key refers to is refused with `Msg 4712`.
- SQL given to `sqlcmd` through a here-document or a pipe reaches it only with
  `docker exec -i`. Without `-i` the container gets no input: `sqlcmd` runs
  nothing and exits 0, so the delete or the staging table is silently skipped
  and the failure shows up later, at the `bcp` call or on the second run.

## Validation rules

- appdb exists (created on a **master** connection) BEFORE any seed statement runs.
- Rows are inserted parent-first, in foreign-key order; no constraint is disabled to load out of order.
- A `bcp` load into a table that has a foreign key passes `-h CHECK_CONSTRAINTS`, or goes through a staging table and an `INSERT ... SELECT`.
- Volume generation is set-based (numbers/tally), not a row-by-row loop; large loads run in a transaction.
- All programmatic inserts (Node, Python) use parameterized statements, never string-concatenated values.
- Sample data contains no real PII and no secrets; connection strings use `User Id=`/`Password=`/`Database=`.
- The target image is the engine image, never `mcr.microsoft.com/mssql/server`; `EngineEdition` is 5.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlcmd`**: go-sqlcmd 1.10.0
- **`bcp`**: bcp 18.6.0002.1
- **`dotnet`**: .NET SDK 8.0.421

Verify the installed commands before changing resources:

```bash
sqlcmd --version
bcp -v
dotnet --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Run the seed twice and require the requested stable counts, no orphaned rows, and unchanged protected rows.
- **Cleanup verification:** Remove seed-owned rows or drop the disposable database, then remove temporary CSV and script copies.
- Report success only after both observations pass.

## Do not

- Do not seed before appdb exists; the engine does not auto-create it.
- Do not insert child rows before their parents (you will hit `Msg 547`).
- Do not commit real PII, customer data, or secrets as sample data.
- Do not use the SQL Server image (`mcr.microsoft.com/mssql/server`), and do not add a registry sign-in or `--platform` for the engine image.
- Do not build inserts with string concatenation; use parameters (or, for T-SQL fixtures, quoted literals you control).
- Do not use `USE appdb`; select the database in the connection string or with `-d appdb`.

## References

- [references/seed-snippets.md](references/seed-snippets.md): copy-pasteable seed recipes: multi-table T-SQL in FK order, a set-based generate-1000-rows example, `bcp` for local CSVs and Blob-based `BULK INSERT`, and Node (`@faker-js/faker` + `mssql`) and Python (`Faker` + `pyodbc`) parameterized inserts. Read it once you know your data source and stack.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [BULK INSERT (T-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/statements/bulk-insert-transact-sql): bulk-load a data file into a table.
- [bcp utility](https://learn.microsoft.com/en-us/sql/tools/bcp-utility): bulk copy data in/out from the command line.
- [SqlConnection connection string keywords](https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring): the full keyword table.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
