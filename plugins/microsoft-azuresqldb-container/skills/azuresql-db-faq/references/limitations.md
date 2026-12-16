# Known limitations (snapshot)

This is a snapshot for offline use. For what the container includes and does not
include, the **live product FAQ is the source of truth**:
https://microsoft.github.io/azure-sql-dev-hub/container/faq.html (feature lists at
`#feature-availability`). If they disagree, trust the live page and report
the drift. The sections after that list are this skill's own record of how the engine
behaves; do not cite the FAQ for them. When a user hits something not listed, point them to
https://aka.ms/azuresqldb-container-bug to file an issue.

## Not included in the container (the product FAQ's list)

- **Auditing.** Audit to Log Analytics or Storage is a cloud target and is not applicable on the container in any case.
- **Backup and restore.** T-SQL `BACKUP` and `RESTORE` are not supported (`Msg 40510`; see below).
- **Change Data Capture.**
- **Change Event Streaming.**
- **Global Query.**
- **Always Encrypted with secure enclaves.** Basic Always Encrypted works; secure enclaves need host TEE support.
- **Azure Key Vault integration** for TDE and Always Encrypted.

**x64 only for now:** full-text search, PolyBase Parquet (`OPENROWSET`, `CREATE EXTERNAL TABLE`, `CREATE EXTERNAL TABLE AS SELECT`) and extensibility runtimes are not available on an ARM64 host yet.

## Differences to plan around

1. **A pass in the container does not settle the cloud.** The product FAQ says the container does not behave exactly like the managed service. A statement that runs locally does not show that the container includes the feature either: `sys.sp_cdc_enable_db` returns without error on the current image although Change Data Capture is on the not-included list. Workaround: validate against a real Azure SQL Database once before declaring readiness.
2. **Database defaults.** A new database in the container has collation `SQL_Latin1_General_CP1_CI_AS`, compatibility level 170, read committed snapshot isolation on and Query Store on. The cloud database you deploy to can have been created with other options. Workaround: compare `collation_name`, `compatibility_level` and `is_read_committed_snapshot_on` in `sys.databases` on both, and set what you depend on explicitly.
3. **Graphical tools.** The product documentation has an SSMS quickstart and a guided local container setup in the VS Code MSSQL extension. If a graphical tool shows an error that `sqlcmd` or a driver does not, carry on with `sqlcmd` or a driver and report the error at https://aka.ms/azuresqldb-container-bug. The MSSQL extension's GitHub Copilot integration works (https://aka.ms/vscode-mssql-copilot-docs).

## Known behavior gaps (differences from the cloud)

- **ARM64 hosts: three features are x64 only for now.** The image has native `linux/amd64` and `linux/arm64` variants and the container runtime picks the one that matches the host, so do not pass `--platform`. On an ARM64 host the native image does not yet have full-text search, PolyBase Parquet or extensibility runtimes. To use one of them there, force the x64 image under emulation with `--platform linux/amd64` (Docker) or `platform: linux/amd64` (compose) and accept the speed of emulation. Do not promise a date for them on ARM64. Feature requests: https://aka.ms/azuresqldb-container-feature-request
- **Backup and restore.** The container does not support `BACKUP DATABASE` / `RESTORE DATABASE` (they return `Msg 40510` in any session). Azure SQL Database in the cloud likewise does not support them. Use a Docker named volume for local persistence; use Azure SQL Database in the cloud for managed backups, point-in-time restore, and geo-replication.
- **Resource governance.** No per-database DTU or vCore caps (those are cloud SKU properties).
- **Connection model: `master` is for provisioning only.** `USE` cannot switch databases: naming another database returns Msg 40508, from a user-database session and from a `master` connection alike, exactly as in Azure SQL Database in the cloud. From `master`, a three-part name returns Msg 40515 and `SHUTDOWN` returns Msg 40510. `BACKUP`/`RESTORE` are not supported in any session (Msg 40510). Use `master` only to `CREATE`/`DROP DATABASE` and create logins; do app work on the user database.
- **Two-step provisioning.** The container does not create an application database on its own. Create the database on a `master` connection, then connect with the database named in the connection.
- **Public preview, not production.** The image is public on Microsoft Container Registry (`mcr.microsoft.com/mssql/azure-sql-db-server:latest`), with nothing to sign up for and no `docker login`. The container is for development, testing, CI and demos, not production.
- **Vector index restrictions.** The container supports `CREATE VECTOR INDEX` (DiskANN). Three rules apply: the session needs `SET QUOTED_IDENTIFIER ON`; the table needs at least 100 rows with non-null vectors (`Msg 42266` below that); and `TRUNCATE TABLE` is refused while the index exists (`Msg 42232`). A security policy and a vector index can share a table: the public preview image accepts both orders (earlier private preview builds refused them, `Msg 37579` policy after index, `Msg 42244` index after policy), but the index is not used under the policy (`FORCE_ANN_ONLY` fails with `Msg 8622`), and Azure SQL Database behaves the same way. Neither is documented, so check on the service. A `vector` column tops out at 1998 dimensions (`Msg 2717` above that), and that ceiling applies in the cloud too. Only `SELECT TOP (N) WITH APPROXIMATE ... FROM VECTOR_SEARCH(...)` reads the index; a `VECTOR_DISTANCE` query is always exact, never uses the index, and raises no warning. Full-scan top-k stays exact and stays the right choice for a small table. The `azuresql-db-rag` skill carries the detail.

## Out of scope by design

- **Cloud-only management surfaces** (Azure portal, CLI, ARM, Bicep, Terraform) target the cloud service, not the container.
- **PaaS multi-tenancy controls** (elastic pools, hyperscale, serverless auto-pause) are cloud service-tier features, not engine features.
- **SQL Server behavior** not in Azure SQL Database (SQL Agent, FILESTREAM, full Service Broker, Windows Authentication / NTLM, cross-server distributed transactions) is intentionally absent.
