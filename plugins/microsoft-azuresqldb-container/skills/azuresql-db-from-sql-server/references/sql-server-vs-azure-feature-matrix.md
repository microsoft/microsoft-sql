# SQL Server image vs Azure SQL Database container: feature matrix

How a `mcr.microsoft.com/mssql/server` setup maps to the Azure SQL
Database container. Use this when auditing a project for migration.

## Contents

- [Identity and connection](#identity-and-connection)
- [Carries over unchanged](#carries-over-unchanged)
- [Changes behavior](#changes-behavior)
- [Gone: remove or replace](#gone-remove-or-replace)
- [New capabilities](#new-capabilities)

## Identity and connection

| Aspect | SQL Server image | Azure SQL Database container |
|---|---|---|
| Image | `mcr.microsoft.com/mssql/server` | `mcr.microsoft.com/mssql/azure-sql-db-server:latest` |
| Registry | public (mcr) | public (mcr); nothing to sign up for and no `docker login` |
| `EngineEdition` | 2/3/4/8 | 5 |
| `Edition` | e.g. 'Developer Edition' | 'SQL Azure' |
| Architecture | Multi-arch | native `linux/amd64` and `linux/arm64`; the container runtime picks the one that matches the host, so do not pass `--platform`. On an ARM64 host the native image does not yet have full-text search, PolyBase Parquet or extensibility runtimes; those are x64 only for now |
| Port | 1433 | 1433 |
| Login | SA / SQL auth | SA / SQL auth (same) |

## Carries over unchanged

- The SA login and a complex `MSSQL_SA_PASSWORD` (8+ chars, upper/lower/digit/symbol).
- `ACCEPT_EULA=Y`.
- Port 1433 and `TrustServerCertificate=true` for the self-signed cert.
- Core T-SQL: tables, views, indexes, stored procedures, functions, triggers,
  most data types, transactions within a single database.
- sqlcmd as the CLI (use `-C` to trust the cert, `-d appdb` to pick the database).

## Changes behavior

| Behavior | SQL Server image | Azure SQL Database container | What to do |
|---|---|---|---|
| Database creation | apps often auto-create or use a pre-created DB | engine does NOT auto-create on connect | `CREATE DATABASE appdb` on a master connection first |
| Switching DBs | `USE appdb` works | `USE` naming another database returns `Msg 40508`, from a user-database session and from a `master` connection alike, exactly as in the cloud | select DB in the connection string (`Database=appdb` / `-d appdb`); avoid `USE`; use `master` for provisioning only |
| master DB | used freely | provisioning only | do real work on the user DB |
| `IF DB_ID('appdb') IS NULL CREATE DATABASE appdb` | creates the database once and skips it afterwards | on a `master` connection `DB_ID('appdb')` is `NULL` even when `appdb` exists, so the second run fails with `Msg 1801` | `IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb` |
| Auto init scripts | many setups copy SQL into the image | `/docker-entrypoint-initdb.d/*.sql` NOT honored | seed with `sqlcmd -d appdb -i seed.sql` after provisioning |
| Readiness | varies | not ready when `docker run` returns | retry loop with `sqlcmd -C -b -l 2`; provision appdb in the loop |

## Gone: remove or replace

These exist in the SQL Server image but not in the Azure SQL Database engine. Find and
remove or replace every usage.

| Feature | Why it is gone | Replacement |
|---|---|---|
| SQL Server Agent (jobs, schedules) | not part of the Azure SQL Database engine | external scheduler (cron, app-side scheduler) |
| FILESTREAM / FileTable | not supported | store blobs in columns or external object storage |
| Full Service Broker (cross-instance messaging) | not supported | app-level queue or messaging service |
| Cross-server distributed transactions (MS DTC, linked servers) | single-database engine | redesign to single-DB operations or app-coordinated work |
| Windows Auth / NTLM / `Integrated Security=true` | not supported | SA / SQL authentication |
| Cross-database `USE` and three-part cross-DB queries | single-DB model | keep objects in one user database |

## New capabilities

- Native `VECTOR(n)` column type and `VECTOR_DISTANCE('cosine', a, b)` for
  embedding search. Insert with `CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))` where `n` is a literal,
  never a bind parameter. `CREATE VECTOR INDEX` (DiskANN) **works on this
  image**. It needs
  `SET QUOTED_IDENTIFIER ON` and at least 100 rows with non-null vectors
  (`Msg 42266` below that). Full-scan top-k stays exact and stays the right
  choice for a small table.
- Behavior matches Azure SQL Database, so local dev catches Azure-specific
  differences before deployment.
