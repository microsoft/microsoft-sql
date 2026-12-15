---
name: azuresql-db-faq
description: "Use when asking what the local Azure SQL Database container (public preview) supports or why it differs from the cloud: can I back up, why USE fails, can't create a vector index, SSMS errors."
---

# The Azure SQL Database container: capabilities, limits, and why

Use this skill to answer "can I / why can't I / is X supported / what's different
from the cloud" questions accurately, instead of guessing from general SQL Server
or Azure SQL Database knowledge. A base model does not know this preview product's
specifics, and the honest answers are often nuanced.

The container reports `EngineEdition` 5, Edition `SQL Azure`, build `12.0.2000.8`. It refuses
`BACKUP` and `RESTORE` with `Msg 40510`, `USE` naming another database with `Msg 40508` (from
every session, a `master` connection included),
`SET CONTAINMENT = PARTIAL` with `Msg 12844` (`Msg 12824` on private preview builds), and `BULK INSERT` from a local file with `Msg 12713`.
Private preview image tags through `18.0.226_4_147` also refused a contained user with `Msg 33233`;
the public preview image accepts it. The feature lists this skill summarises track the product
FAQ (https://microsoft.github.io/azure-sql-dev-hub/container/faq.html#feature-availability),
which moves independently of this skill, so read the live page before repeating a claim about
what the container includes or leaves out.

## The mental model: engine vs. managed service vs. SQL Server

The container is the **Azure SQL Database engine, running locally**. It is not the
managed cloud service, and it is not SQL Server. Sort almost any
"is X supported" question into one of four buckets and the answer follows:

1. **Engine features -> present.** T-SQL dialect, system views, `VECTOR` type and
   `VECTOR_DISTANCE`, Always Encrypted (basic).
   `SERVERPROPERTY('EngineEdition')` returns `5`, `Edition` is `'SQL Azure'`.
   The exceptions are the product FAQ's "not included" list: auditing, Change Data
   Capture, Change Event Streaming, Global Query, Always Encrypted with secure
   enclaves, and Azure Key Vault integration for TDE and Always Encrypted. On an
   ARM64 host the native image does not yet have full-text search, PolyBase Parquet
   or extensibility runtimes; those are x64 only for now.
2. **Managed-service features -> NOT present.** Automated backups, point-in-time
   restore, geo-replication, elastic pools, hyperscale, serverless auto-pause,
   per-database DTU/vCore caps, audit-to-cloud, and Azure portal / CLI / ARM
   management. These wrap the engine in the cloud; the container is only the engine.
3. **SQL Server-only features -> intentionally absent** (they are not in Azure
   SQL Database either): SQL Agent jobs, FILESTREAM / FileTable, full cross-instance
   Service Broker, linked servers, cross-server distributed transactions, Windows
   Authentication / NTLM.
4. **Not the managed service -> check in the cloud.** The container does not behave
   exactly like Azure SQL Database (the product FAQ says so), so a pass in the
   container does not settle what the cloud database will do. `CREATE VECTOR INDEX` used to be a
   gap here and no longer is: it works. See below.

## Most-asked questions (quick answers)

- **"Can I run this container in Azure / in production?"** No. It is your local inner loop (development, testing, CI, demos), not a production database. For production, deploy the same code to Azure SQL Database in the Microsoft Azure cloud (the outer loop), usually by changing only the connection string. You do not run this container in Azure.
- **"Is it still a preview? Does it cost anything?"** It is a public preview, for development, testing, CI and demos, not production. It is free for local development and testing, and you do not need an Azure subscription or a credit card to run it locally.
- **"What does the container include, and what does it leave out?"** Check the features on your image and architecture against the current product FAQ. **Included:** query processing, rowstore, columnstore and transactions; in-memory storage; Query Store and Extended Events; XML and JSON; Microsoft Entra authentication; data classification, dynamic data masking, permissions and row-level security; basic Always Encrypted; cell-level encryption and TDE; Change Tracking; SQL Ledger; built-in CLR types (spatial, hierarchy); AI functions; native vectors and vector search. **Not included:** auditing; T-SQL `BACKUP` and `RESTORE`; Change Data Capture; Change Event Streaming; Global Query; Always Encrypted with secure enclaves; Azure Key Vault integration for TDE and Always Encrypted. **x64 only for now:** full-text search, PolyBase Parquet (`OPENROWSET`, `CREATE EXTERNAL TABLE`, `CREATE EXTERNAL TABLE AS SELECT`) and extensibility runtimes. The lists move, so check the live page: https://microsoft.github.io/azure-sql-dev-hub/container/faq.html#feature-availability
- **"Can I take a backup?"** No: the container refuses `BACKUP DATABASE` and `RESTORE DATABASE` with **Msg 40510 ("not supported in this version")**, in every session. Azure SQL Database in the cloud likewise does not support them, because backups there are managed by the platform (not run with the `BACKUP` statement). For local data persistence, use a Docker named volume (`-v sqldb-data:/var/opt/mssql`); for managed backups, point-in-time restore, or geo-replication, use Azure SQL Database in the cloud.
- **"Why does `USE otherdb` fail with Msg 40508?"** Because `USE` cannot switch databases here. Naming another database returns `Msg 40508`, from a user-database session and from a `master` connection alike, exactly as in Azure SQL Database in the cloud. Always select the target database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd).
- **"Why does connecting fail until I create the database?"** The engine does **not** auto-create databases on connect. Provision once on a `master` connection (`CREATE DATABASE appdb`), then connect with `Database=appdb`.
- **"Is a non-x64 host supported? / Is there an ARM64 build?"** Yes. The image has native `linux/amd64` and `linux/arm64` variants and the container runtime picks the one that matches the host, so do not pass `--platform`. On an ARM64 host (Apple silicon, Windows on Arm, ARM64 Linux) the native image does not yet have full-text search, PolyBase Parquet or extensibility runtimes; those are x64 only for now. To use one of them on an ARM64 host, force the x64 image under emulation with `--platform linux/amd64` (Docker) or `platform: linux/amd64` (compose) and accept the speed of emulation. Do not promise a date for them on ARM64. If the user wants one of them there natively, point them at https://aka.ms/azuresqldb-container-feature-request.
- **"Why can't I `CREATE VECTOR INDEX`?"** You probably can: the DiskANN index builds and `VECTOR_SEARCH` returns ranked results against it. Two things stop the statement: `SET QUOTED_IDENTIFIER ON` is required and is off by default in `sqlcmd` (without it, **Msg 1934**, which names `'QUOTED_IDENTIFIER'` inside a long list of index features and reads like an index problem), and the table needs at least **100 rows with non-null vectors** (below that, **Msg 42266**). Once the index exists, `TRUNCATE TABLE` on that table is refused (**Msg 42232**) and `DROP VECTOR INDEX` is not a statement (use `DROP INDEX name ON dbo.table`). Full-scan top-k stays exact and stays the right choice for a small table. Full detail: the `azuresql-db-rag` skill.
- **"Is Microsoft Entra ID (Azure AD) authentication supported?"** Yes. Configure it with `MSSQL_AAD_CLIENT_ID`, `MSSQL_AAD_PRIMARY_TENANT`, and `MSSQL_AAD_CERTIFICATE_FILE_PATH` plus a mounted `.pfx` (empty export password). Optionally set `MSSQL_AAD_SERVER_ADMIN_NAME`, `MSSQL_AAD_SERVER_ADMIN_TYPE` (`0` = user, `1` = group), and `MSSQL_AAD_SERVER_ADMIN_SID` to bootstrap an Entra server admin at start. SQL auth (`sa`) remains the simple local default. Open `references/entra-auth.md` in the `azuresql-db-container` skill before configuring any of this. Also see the product's [get-started page](https://microsoft.github.io/azure-sql-dev-hub/container/get-started.html).
- **"Why does SSMS / the MSSQL extension throw errors?"** The product documentation has an SSMS quickstart and a guided local container setup in the VS Code MSSQL extension, so both are documented paths. If a graphical tool shows an error that `sqlcmd` or a driver does not, carry on with `sqlcmd` or a driver (the **azuresql-db-container** skill has the command line) and report the error at https://aka.ms/azuresqldb-container-bug. The MSSQL extension's GitHub Copilot integration also works (https://aka.ms/vscode-mssql-copilot-docs).
- **"Where is the image? Do I have to sign up or sign in?"** The image is public on Microsoft Container Registry: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`. There is nothing to sign up for and no `docker login`, on a workstation or in CI; `latest` is the only tag the product documentation names. A pull that fails is a network, proxy or registry-mirror problem, not a credentials problem. A script written for an earlier private preview may still carry a registry sign-in and another image name: delete the sign-in and use the image above.
- **"My engine is missing a recent fix, or behaves like an older build."** `:latest` is a moving tag, but `docker run` reuses the copy already on disk (Docker's default pull policy is `missing`), so you can silently stay on a stale build. Refresh with `docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest`, then follow the upgrade procedure. An existing container keeps its original image. To upgrade, pull the image, choose a new `CONTAINER_NAME` and unset `HOST_PORT` or set a different free port, migrate the data, verify it, then switch the connection string. Keep the old container until the migration is verified. See the `azuresql-db-container` skill's image reference.
- **"My query works locally but fails in the cloud."** The container does not behave exactly like the managed service (the product FAQ says so), so a pass in the container does not settle what the cloud database will do. A statement that runs locally does not show that the container includes the feature either: `sys.sp_cdc_enable_db` returns without error on the current image although Change Data Capture is on the FAQ's not-included list. Validate against a real Azure SQL Database once before declaring readiness (the `azuresql-db-local-to-cloud` skill can provision a target for a one-shot check).
- **"Why does `CREATE USER ... WITH PASSWORD` fail when I make an app user?"** It depends on the image build. Private preview image tags through `18.0.226_4_147` refused a SQL contained user with **Msg 33233**; the public preview image accepts it, as Azure SQL Database does. On no build can you turn containment on: `ALTER DATABASE ... SET CONTAINMENT = PARTIAL` fails with **Msg 12844** on the public preview image ("this functionality is not available in the current edition"), and with **Msg 12824** on private preview builds, which asks for an `sp_configure` setting that this engine does not have. A server login plus a mapped user works on every build: `CREATE LOGIN applogin WITH PASSWORD='...'` on `master`, then `CREATE USER appuser FOR LOGIN applogin` + role grants on `appdb`. Entra `CREATE USER ... FROM EXTERNAL PROVIDER` does work, but only on a container started with Entra configured (`MSSQL_AAD_*`). Without it the statement fails on every build, and the failure never names the missing configuration: the public preview image answers **Msg 33159**, "Principal '...' could not be created. Only connections established with Active Directory accounts can create other Active Directory users."; private preview image tag `18.0.226_4_147` answered **Msg 33134**, "Principal '...' could not be resolved. Error message: 'Unable to query Azure AD certificate from local cert store.'", and private preview build `18.0.310.0_253` ended the session (**Msg 596**, "Cannot continue the execution because the session is in the kill state"). Full recipe: the `azuresql-db-auth` skill.
- **"Why does my setup fail with Msg 1801, 'Database appdb already exists', the second time I run it?"** Because the create is guarded with `IF DB_ID('appdb') IS NULL`. On a `master` connection `DB_ID('appdb')` is `NULL` even when `appdb` exists, here and in Azure SQL Database in the cloud, so the guard lets `CREATE DATABASE` run again. Guard it with `IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb')`.
- **"Where do I report a bug in the container?"** https://aka.ms/azuresqldb-container-bug. Include the image version, the host OS and architecture, the startup command, the client tool and version, logs, and a minimal reproduction. The `azuresql-db-feedback` skill drafts the report.

Open [references/faq.md](references/faq.md) when the quick answers above do not cover the
question, and [references/limitations.md](references/limitations.md) when the user needs the
current gap list with a workaround.

## Always do

- Answer from this skill, not from general SQL Server / Azure knowledge.
- When the question is about a feature the container does not include, give the
  workaround and point to the product FAQ, whose feature lists are the live ones:
  https://microsoft.github.io/azure-sql-dev-hub/container/faq.html#feature-availability
- Distinguish "the engine does not do this" (a real gap) from "the managed cloud
  service does this, the engine does not" (by design) from "SQL Server does
  this, Azure SQL Database does not" (intentionally absent).
- If this skill's answer was wrong, outdated, or missing, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.

## Never do

- Never claim a managed-service feature (automated backup, PITR, geo-replication,
  elastic pools, portal management) exists on the container.
- Never tell a user to sign up, run `docker login`, or add `--platform linux/amd64` to get
  the image; it is public and has a native `linux/arm64` variant. Forcing the x64 image on
  an ARM64 host is only for full-text search, PolyBase Parquet or extensibility runtimes.
- Never call the container production-ready; it is a public preview, for development,
  testing, CI and demos, not production.
- Never claim `BACKUP DATABASE` / `RESTORE DATABASE` work on the container; they return Msg 40510. (Azure SQL Database in the cloud likewise does not support them.) Use a Docker named volume for local persistence.

## Validation rules

- The answer came from this skill, not from general SQL Server or Azure knowledge.
- The answer names which of the three it is talking about: the container, Azure SQL Database in the cloud, or SQL Server. A claim that does not say which one is not an answer.
- Any error number quoted appears in this skill, or in the full question list, which you open when the quick answers do not cover it. An invented message number is worse than saying you do not know.
- A claim that a feature is included or not included was checked against the product FAQ's feature lists before it was stated, since those lists move and this skill carries a snapshot.
- The answer for an ARM64 host says the image runs natively without `--platform`, and names the three features that are x64 only for now.
- If the question needed a command line rather than an answer, the user was handed to the skill that owns it rather than given a recipe from here.

## Minimum tool versions

Use only the tools needed by the selected recipe, at or above these minimum versions:

- **`sqlcmd`**: go-sqlcmd 1.10.0

Verify the installed commands before changing resources:

```bash
sqlcmd --version
```

A missing command, an older version, or a nonzero version check is a prerequisite failure.

## Check it worked

- **Positive verification:** Run the command or query named in the selected answer and compare its output with the answer’s stated result.
- **Cleanup verification:** Remove any temporary database, container, files, or identities created only to verify the answer.
- Report success only after both observations pass.

## References

- [references/faq.md](references/faq.md): the full question-and-answer list with the "why" behind each capability and gap, grouped by bucket; read it when the quick answers above do not cover the question.
- [references/limitations.md](references/limitations.md): an offline snapshot of the known limitations (the product FAQ's not-included list, differences to plan around, behavior gaps, out-of-scope items); read it when the user needs the current gap list and a workaround.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [Connect and query Azure SQL Database](https://learn.microsoft.com/en-us/azure/azure-sql/database/connect-query-content-reference-guide): per-language quickstarts, connection info, TLS, and drivers for the cloud service.
- [VECTOR data type (T-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/data-types/vector-data-type): VECTOR(n) syntax, limits, and driver support.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
