# PaaS parity checklist

This container is the Azure SQL Database engine (EngineEdition 5), not SQL
Server. Some SQL Server features are intentionally absent because
they are not part of the PaaS surface. Validate features against the cloud
before declaring readiness.

## Not present (vs SQL Server)

- **SQL Server Agent**: no Agent jobs/schedules. Use an external scheduler.
  `sys.databases` lists `master` and the user databases from a `master`
  connection, and `master` plus the current database from a user database. There is
  no `msdb` to read: `sys.databases` does not list one,
  `OBJECT_ID('msdb.dbo.sysjobs')` is `NULL`, and a three-part reference to
  another database is refused with `Msg 40515` in any case.
- **FILESTREAM / FileTable**: not available.
- **Full Service Broker**: not the full SQL Server Service Broker surface; do
  not assume cross-instance broker messaging.
- **Cross-server DTC / distributed transactions**: no cross-server MSDTC.
- **Windows Authentication / NTLM**: not available; use SQL authentication
  (`sa` or a SQL login) with the standardized connection string.
- **`sp_configure`**: absent, not blocked. It returns `Msg 2812` ("Could not find
  stored procedure 'sp_configure'"), which is a missing object rather than a
  refusal, so no permission or flag unblocks it. Instance-level tuning has no
  equivalent here; drop the step rather than trying to translate it.
- **`DB_ID` for another database**: `NULL`, as in Azure SQL Database in the
  cloud. `DB_ID('appdb')` is `NULL` on a `master` connection even when `appdb`
  exists, so `IF DB_ID('appdb') IS NULL CREATE DATABASE appdb` fails with
  `Msg 1801` on its second run. Test `sys.databases` on `master` instead.
- **Cross-database `USE`**: `USE` cannot switch databases. Naming another
  database returns `Msg 40508`, from a user-database session and from a
  `master` connection alike, exactly as in Azure SQL Database in the cloud.
  Always select the
  target database in the connection string (`Database=appdb`, or `-d appdb` for
  sqlcmd). See `connection-model.md`.

## Vectors: present, and the index works

- `VECTOR(n)` column type and `VECTOR_DISTANCE('cosine', a, b)` are available.
- Insert with `CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))` where **n is a
  literal dimension, never a bind parameter**. A parameterized dimension fails
  with "Incorrect syntax near '@P3'". The inner `CAST(? AS NVARCHAR(MAX))` keeps
  a real embedding's JSON (which exceeds the driver's 4000-char threshold) from
  being sent as ntext, which the engine rejects (error 529).
- `CREATE VECTOR INDEX` (DiskANN) **works on this image**.
  It needs `SET QUOTED_IDENTIFIER ON`
  in the session running the DDL (`Msg 1934` without it, which names the setting
  among a long list of index features) and at least 100 rows with non-null vectors (`Msg 42266`
  below that). Once it exists, `TRUNCATE TABLE` on that table is refused
  (`Msg 42232`).
- Full-scan top-k with `ORDER BY VECTOR_DISTANCE(...)` stays exact and stays the
  right choice for a small table. Reach for the index once a full scan hurts.

See the `azuresql-db-rag` task skill for full patterns.

## Public preview limits

- **Not included in the container** (the product FAQ's list): auditing; T-SQL
  `BACKUP` and `RESTORE` (`Msg 40510` in any session; Azure SQL Database in the
  cloud likewise does not support them); Change Data Capture; Change Event
  Streaming; Global Query; Always Encrypted with secure enclaves; Azure Key Vault
  integration for TDE and Always Encrypted. `sys.sp_cdc_enable_db` does not fail
  on the current image, which is not a reason to build on Change Data Capture here.
- **x64 only for now**: full-text search, PolyBase Parquet (`OPENROWSET`,
  `CREATE EXTERNAL TABLE`, `CREATE EXTERNAL TABLE AS SELECT`) and extensibility
  runtimes are not available on an ARM64 host yet. See `image-and-registry.md`.
- **`master` is for provisioning only**: `USE`, three-part names (`Msg 40515`)
  and `SHUTDOWN` (`Msg 40510`) are refused there as they are in a user database.
  Never develop or validate
  against `master`; use it only to
  `CREATE`/`DROP DATABASE` and create logins, then connect directly to the user
  database.
- **Two-step provisioning flow**: create the database on a `master` connection,
  then connect with the database named in the connection. The container does
  not create an application database on its own.
- **Not the managed service, and not for production**: Azure SQL Database
  includes cloud services and operational capabilities that do not apply to a
  local development container. The container is for development, testing, CI
  and demos.

## How to validate parity

Because this is the same engine family as the cloud, treat the cloud as the
source of truth:

1. Confirm identity locally: `SELECT SERVERPROPERTY('EngineEdition')` returns
   `5` and `SERVERPROPERTY('Edition')` returns `'SQL Azure'`.
2. For any feature you depend on (Agent-like scheduling, broker, distributed
   transactions, auth mode), confirm it exists in Azure SQL Database before
   building on it. If it is in the "not present" list above, design around it.
3. For features that are still changing during the preview, re-check the
   product FAQ before
   declaring production readiness. Where a published limitation and the engine
   disagree, say so and give the engine's actual behavior rather than picking one
   silently.

## Do not

- Do not assume SQL Server features (Agent, FILESTREAM, full Service Broker,
  cross-server DTC, Windows Auth) are available.
- Do not declare readiness without validating the feature against Azure SQL
  Database in the cloud.
- Do not pass the `VECTOR` dimension as a bind parameter.
- Do not run `CREATE VECTOR INDEX` without `SET QUOTED_IDENTIFIER ON`, and do not
  build it on fewer than 100 rows with non-null vectors.
- Do not expect a vector index to serve a query on a table that has a security
  policy. The public preview image and Azure SQL Database accept the two on one
  table, in either order, and then do not use the index under the policy.
  (Earlier private preview builds refused both orders with `Msg 37579` and `Msg 42244`.)
