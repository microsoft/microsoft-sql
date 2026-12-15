# FAQ: capabilities and limits, with the why

## Contents

- [Development vs production](#development-vs-production)
- [Backups and recovery](#backups-and-recovery)
- [Connection model and databases](#connection-model-and-databases)
- [Vectors / AI](#vectors--ai)
- [Platform / image / access](#platform--image--access)
- [Tooling](#tooling)
- [Parity with the cloud](#parity-with-the-cloud)
- [SQL Server features (intentionally absent, like the cloud)](#sql-server-features-intentionally-absent-like-the-cloud)
- [Managed-service surfaces (not applicable to a container)](#managed-service-surfaces-not-applicable-to-a-container)

Grouped by the four buckets from `SKILL.md`. When a question is not here, fall back
to the bucket model and the product FAQ, whose feature lists are the live ones:
https://microsoft.github.io/azure-sql-dev-hub/container/faq.html#feature-availability

## Development vs production

**Can I run this container in Azure, or use it as my production database?** No. The container is
for **local development** (your inner loop): development, testing, CI, and demos. It is not a
production database and is not meant to be deployed to Azure or run as a production service. For
production, deploy the same application code to **Azure SQL Database** in the Microsoft Azure cloud
(the outer loop), typically by changing only the connection string; the cloud service provides
managed backups, high availability, scaling, and security. You connect your app to Azure SQL
Database in the cloud; you do not run this container there.

**Is it still a preview? Does it cost anything?** It is a public preview, for
development, testing, CI and demos, not production. It is free for local development and
testing, and you do not need an Azure subscription or a credit card to run it locally.

## Backups and recovery

**Can I back up a database?** No. The container refuses `BACKUP DATABASE` and
`RESTORE DATABASE` with `Msg 40510` ("not supported in this version of SQL Server")
in every session: the statement errors from both a `master` and a user-database
connection. Azure SQL Database in the cloud likewise does not support
these statements, because backups there are a managed platform service, not something
you run with `BACKUP`.

**Then how do I keep my data, or recover it?** For local persistence across container
restarts, mount a Docker named volume: `-v sqldb-data:/var/opt/mssql`. To move a
schema and data around, use SqlPackage (`.dacpac`/`.bacpac`) or migration scripts, not
`BACKUP`. For real managed backups, point-in-time restore, and geo-replication, use
Azure SQL Database in the cloud, where the platform provides them.

## Connection model and databases

**Why does `USE otherdb` return Msg 40508?** `USE` cannot switch databases here. Naming
another database returns `Msg 40508`, from a user-database session and from a `master`
connection alike, exactly as in Azure SQL Database in the cloud. Always select the target
database in the connection string (`Database=appdb`, or `-d appdb` for sqlcmd). (`USE`
naming the session's own database is accepted.) A `master` connection cannot reach into
a user database any other way either: a three-part name such as `appdb.dbo.Orders`
returns `Msg 40515` there. `master` is for provisioning only (`CREATE DATABASE`,
`DROP DATABASE`, `CREATE LOGIN`), not application work.

**Why do I have to create the database first?** The engine does not auto-create a
database on connect, and it does not run `/docker-entrypoint-initdb.d/*.sql` (that is
a Postgres/MySQL convention). Provision once on `master` with `CREATE DATABASE appdb`
inside the ready-wait loop, then connect with `Database=appdb`. (`appdb` is an example
name; use whatever you like.)

**Why is there a two-step "provision on master, then reconnect" dance?** Because the
engine does not create application databases on its own, and `USE` cannot move a
`master` session into one. Create the database on a `master` connection, then connect
with the database named in the connection.

## Vectors / AI

**Why can't I `CREATE VECTOR INDEX`?** You probably can. The DiskANN index builds and
`VECTOR_SEARCH` returns ranked results against it. Give the reader the two things that
actually stop the statement:

1. `SET QUOTED_IDENTIFIER ON` is required and is off by default in a `sqlcmd` session.
   Without it the statement fails with `Msg 1934`, which names `'QUOTED_IDENTIFIER'`
   inside a long list of index features (indexed views, computed columns, filtered
   indexes, query notifications, XML methods, spatial indexes), so it reads like an
   index problem rather than a session setting.
2. The table needs at least **100 rows with non-null vectors**. Below that it is
   `Msg 42266`, which does name the rule and the actual count.

Once the index exists, `TRUNCATE TABLE` on that table is refused (`Msg 42232`), and
`DROP VECTOR INDEX` is not a statement (use `DROP INDEX name ON dbo.table`). Full-scan
top-k with `ORDER BY VECTOR_DISTANCE(...)` stays exact and stays the right choice for a
small table. The `azuresql-db-rag` skill has the full list.

**Why does my embedding insert fail with "ntext to vector is not allowed (529)"?**
A long JSON embedding bound as a parameter is sent as ntext. Cast it to NVARCHAR(MAX)
first: `CAST(CAST(? AS NVARCHAR(MAX)) AS VECTOR(n))`, with `n` a literal dimension.
(529 is the error number; the dimension, e.g. 768, is unrelated.)

## Platform / image / access

**Is a non-x64 host supported?** Yes. The image has native `linux/amd64` and
`linux/arm64` variants and the container runtime picks the one that matches the host, so
do not pass `--platform`. That covers x64 and ARM64 hosts (Apple silicon, Windows on Arm,
ARM64 Linux).

**What is missing on an ARM64 host?** On an ARM64 host the native image does not yet have
full-text search, PolyBase (Parquet through `OPENROWSET`, `CREATE EXTERNAL TABLE` and
`CREATE EXTERNAL TABLE AS SELECT`) or extensibility runtimes; those are x64 only for now.
If one of them fails there, the engine is not broken. To use one of them on an ARM64
host, force the x64 image under emulation with `--platform linux/amd64` (Docker) or
`platform: linux/amd64` (compose) and accept the speed of emulation. For everything else,
omit `--platform`.

**Where is the image, and do I have to sign up or sign in?** The image is public on
Microsoft Container Registry: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`. There
is nothing to sign up for, and no registry account, `docker login` or pull secret is
needed, on a workstation or in CI. `latest` is the only tag the product documentation
names. A pull that fails is a network, proxy or registry-mirror problem, not a credentials
problem. A script or CI workflow written for an earlier private preview may still carry a
registry sign-in and another image name: delete the sign-in and use the image above.

**Why is my container missing a recent engine fix?** `:latest` is a moving tag, but
Docker's default pull policy for `docker run` is `missing`: once a
`:latest` is on disk it reuses that cached copy and never re-checks the registry, so you can
silently keep running a stale build. Refresh with `docker pull mcr.microsoft.com/mssql/azure-sql-db-server:latest`,
then follow the upgrade procedure. An existing container keeps its original image. To upgrade, pull the image, choose a new `CONTAINER_NAME` and unset `HOST_PORT` or set a different free port, migrate the data, verify it, then switch the connection string. Keep the old container until the migration is verified. Prefer an explicit pull over `docker run --pull always` so offline
work still works after the first pull.

**Where do I report a bug in the container?** https://aka.ms/azuresqldb-container-bug.
Include the image version, the host OS and architecture, the startup command, the client
tool and version, logs, and a minimal reproduction. The image version is in the image's
label: `docker image inspect -f '{{index .Config.Labels "com.microsoft.version"}}' mcr.microsoft.com/mssql/azure-sql-db-server:latest`.
The `azuresql-db-feedback` skill drafts the report.

## Tooling

**Why does SSMS or the VS Code MSSQL extension UI throw errors?** The product
documentation has an SSMS quickstart and a guided local container setup in the VS Code
MSSQL extension, so both are documented paths. If a graphical tool shows an error that
`sqlcmd` or a driver does not, carry on with `sqlcmd` (host, or the copy bundled in the
container via `docker exec`, no install) or any driver/ORM, and report the error at
https://aka.ms/azuresqldb-container-bug. The MSSQL extension's GitHub Copilot integration
also works (for example the schema designer or natural-language SQL):
https://aka.ms/vscode-mssql-copilot-docs.

## Parity with the cloud

**What does the container include, and what does it leave out?** The product FAQ lists
both, and it is the live source:
https://microsoft.github.io/azure-sql-dev-hub/container/faq.html#feature-availability

- **Included:** query processing, rowstore, columnstore and transactions; in-memory
  storage; Query Store and Extended Events; XML and JSON; Microsoft Entra authentication;
  data classification, dynamic data masking, permissions and row-level security; basic
  Always Encrypted; cell-level encryption and TDE; Change Tracking; SQL Ledger; built-in
  CLR types (spatial, hierarchy); AI functions; native vectors and vector search.
- **Not included:** auditing; T-SQL `BACKUP` and `RESTORE`; Change Data Capture; Change
  Event Streaming; Global Query; Always Encrypted with secure enclaves; Azure Key Vault
  integration for TDE and Always Encrypted.
- **x64 only for now:** full-text search, PolyBase Parquet (`OPENROWSET`,
  `CREATE EXTERNAL TABLE`, `CREATE EXTERNAL TABLE AS SELECT`) and extensibility runtimes
  are not available on an ARM64 host yet.

**Does the container behave exactly like the managed Azure service?** No. Azure SQL
Database includes cloud services and operational capabilities that do not apply to a
local development container.

**Is Microsoft Entra ID (Azure AD) authentication supported?** Yes. Configure it
with `MSSQL_AAD_CLIENT_ID`, `MSSQL_AAD_PRIMARY_TENANT`, and
`MSSQL_AAD_CERTIFICATE_FILE_PATH` plus a mounted `.pfx` (export password empty).
Optionally set `MSSQL_AAD_SERVER_ADMIN_NAME`, `MSSQL_AAD_SERVER_ADMIN_TYPE`
(`0` for user, `1` for group), and `MSSQL_AAD_SERVER_ADMIN_SID` (object ID) to
create an Entra server admin when the container starts, so you do not need a
post-init `CREATE LOGIN` / `sp_addsrvrolemember`.

SQL authentication (`sa`) remains the pragmatic local default. Use Entra locally
when you want closer parity with Azure SQL Database in the cloud. Full recipe:
the `azuresql-db-container` skill (`references/entra-auth.md`). Learn tutorial:
https://learn.microsoft.com/sql/linux/security/authentication/container-kubernetes-microsoft-entra-deployment

Also see the product's get-started page:
https://microsoft.github.io/azure-sql-dev-hub/container/get-started.html

**My query works locally but fails when I deploy to Azure SQL Database.** The
container does not behave exactly like the managed service (the product FAQ says so),
so a pass in the container does not settle what the cloud database will do. A statement
that runs locally does not show that the container includes the feature either:
`sys.sp_cdc_enable_db` returns without error on the current image although Change Data
Capture is on the FAQ's not-included list. Validate against a real Azure SQL Database
once before declaring readiness; the `azuresql-db-local-to-cloud` skill can provision
a target database for a one-shot validation pass.

**How do I create a least-privilege app user, and why does `CREATE USER ... WITH
PASSWORD` fail?** It depends on the image build. Private preview image tags through
`18.0.226_4_147` refused a SQL **contained** user (`CREATE USER appuser WITH PASSWORD = '...'`) with
**Msg 33233**, "You can only create a user with a password in a contained database";
the public preview image accepts it, as Azure SQL Database does. On
no build can you turn containment on. On the public preview image
`ALTER DATABASE appdb SET CONTAINMENT = PARTIAL` fails with **Msg 12844**, "ALTER DATABASE
statement failed; this functionality is not available in the current edition of SQL
Server." Private preview builds answered
**Msg 12824**, "The sp_configure value 'contained database authentication' must be
set to 1 in order to alter a contained database", followed by **Msg 5069**, "ALTER
DATABASE statement failed". The setting it names cannot be reached, because
`sp_configure` does not exist on this engine and returns **Msg 2812**, so there is
nothing to configure.
A **server login mapped to a database user** works on every build:
`CREATE LOGIN applogin WITH PASSWORD = '...'` on a `master` connection, then
`CREATE USER appuser FOR LOGIN applogin` plus role grants (`db_datareader` /
`db_datawriter`) on the `appdb` connection. On a build that refuses the contained user
this is the only SQL-authentication path, the inverse of Azure SQL Database in the
cloud, where a contained user is preferred and server logins are limited; the app code
and connection string are identical either way.
Microsoft Entra contained users (`CREATE USER [name] FROM EXTERNAL PROVIDER`) do
work once the container has Entra enabled. On a container with no Entra configuration
the public preview image refuses the statement with **Msg 33159**, "Only connections
established with Active Directory accounts can create other Active Directory users". Full recipes: the `azuresql-db-auth` skill.

**Why does `BULK INSERT` (or `OPENROWSET(BULK ...)`) fail with Msg 12713 on a local file?**
Because the engine reads bulk data only from **Azure Blob Storage**, not the local filesystem,
exactly as Azure SQL Database in the cloud. Pointing `BULK INSERT` at a path inside the container
returns `Msg 12713` ("OPENROWSET is not allowed to read local files"). To load a **local** CSV,
use the `bcp` utility (it streams rows over the connection instead of reading a server-side file)
or a driver/ORM; use `BULK INSERT` only against Blob Storage via a `DATABASE SCOPED CREDENTIAL` +
`EXTERNAL DATA SOURCE`. Recipes: the `azuresql-db-seed` skill.

**Are session/database defaults identical to the cloud?** Compare them with the
database you deploy to. A new database in the container has collation
`SQL_Latin1_General_CP1_CI_AS`, compatibility level 170, read committed snapshot
isolation on and Query Store on; a cloud database can have been created with other
options. Check `collation_name`, `compatibility_level` and
`is_read_committed_snapshot_on` in `sys.databases` on both, and set what you depend on
explicitly.

## SQL Server features (intentionally absent, like the cloud)

**Why are SQL Agent jobs / FILESTREAM / linked servers / Windows Authentication /
cross-server distributed transactions missing?** These exist in SQL Server but not in Azure SQL Database, so they are intentionally absent here too.
Removing a dependency on them is part of being cloud-ready. Use the `sa` login locally
and Microsoft Entra in the cloud instead of Windows Authentication.

## Managed-service surfaces (not applicable to a container)

**Why can't I manage it from the Azure portal / az CLI / ARM / Bicep / Terraform?**
Those target the cloud service, not a local container. **Why no elastic pools,
hyperscale, serverless auto-pause, or DTU/vCore limits?** Those are properties of the
cloud service tiers, not the engine, so the container does not have them (and does not
throttle on them). **Auditing:** the product FAQ lists auditing as not included in the
container; audit to Log Analytics or Storage is a cloud target and is not applicable
locally. **Always Encrypted:** basic functionality works; Always Encrypted with secure
enclaves, which requires host TEE support, is not included in the container.
