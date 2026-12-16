---
name: azuresql-db-auth
description: "Use when an app connects to the local Azure SQL Database container as sa: create a least-privilege user, choose auth per environment, keep the connection string out of source (user-secrets, Key Vault)."
---

# Connect securely to the Azure SQL Database container (least-privilege user, auth, secrets)

`sa` is a bootstrap/admin login for provisioning, not what your application should
connect as. This skill wires the app to a **least-privilege user**, picks the
**auth method per environment** (SQL locally, Microsoft Entra or managed identity
in the cloud, changing only the connection string), secures the connection, and
keeps the secret out of source control.

## Load-bearing facts (inlined; full engine detail in azuresql-db-container)

- This is the **Azure SQL Database engine** (public preview), not the SQL Server
  image `mcr.microsoft.com/mssql/server`. `SERVERPROPERTY('EngineEdition')`
  returns `5`, `Edition` returns `'SQL Azure'`.
- Image: `mcr.microsoft.com/mssql/azure-sql-db-server:latest`, public on
  Microsoft Container Registry. There is nothing to sign up for and no
  `docker login`. The image has native `linux/amd64` and `linux/arm64` variants
  and the container runtime picks the one that matches the host, so do not pass
  `--platform`. Required env
  `ACCEPT_EULA=Y` + a complex `MSSQL_SA_PASSWORD`. Engine listens on 1433.
- The engine does **NOT** auto-create databases. `CREATE DATABASE appdb` on a
  **master** connection first; `USE` cannot switch databases (naming another
  database returns `Msg 40508`, from a user-database session and from a `master`
  connection alike); select the database in the connection string.
- Apps read one `SQL_CONNECTION_STRING` env var; strings use `User Id=` /
  `Password=` / `Database=` and `TrustServerCertificate=true` for the local
  self-signed cert.
- **Container-specific:** on private preview builds through image tag `18.0.226_4_147`, a SQL
  **contained** user (`CREATE USER ... WITH PASSWORD`) does **not** work on the
  container, and you cannot turn it on. `CREATE USER ... WITH PASSWORD` fails with
  `Msg 33233` ("You can only create a user with a password in a contained database").
  `ALTER DATABASE ... SET CONTAINMENT = PARTIAL` fails with `Msg 12824`, which asks
  for the `contained database authentication` setting to be 1, and `sp_configure`
  does not exist on this engine (`Msg 2812`), so there is nothing to set. Create a SQL
  app identity as a **server login mapped to a database user** instead. This is the
  inverse of Azure SQL Database in the cloud, where the contained user is the norm.
  **The public preview image differs:** there `CREATE USER ... WITH PASSWORD`
  succeeds. Partial containment still cannot be turned on there:
  `ALTER DATABASE ... SET CONTAINMENT = PARTIAL` fails with `Msg 12844` ("this
  functionality is not available in the current edition"), and none is needed:
  the user is created without it. The login plus mapped user works on every build.
  On the public preview image the database user with its own password works too,
  and it is the only one of the two that a script connected to `appdb` can create:
  `CREATE LOGIN` runs only on a `master` connection (`Msg 5001`, "User must be in
  the master database", anywhere else).
- **Entra has to be configured on the engine before you can use it.** On a
  container started with no Microsoft Entra ID configuration, `CREATE USER [name] FROM
  EXTERNAL PROVIDER` fails, and the failure depends on the build. The public preview
  image refuses it with `Msg 33159`, "Principal '...' could not be created. Only connections established with Active Directory accounts
  can create other Active Directory users." That text is about the
  session: the statement has to come from a connection that signed in with Microsoft
  Entra ID, and none can until Entra is configured on the engine. Private preview image
  tag `18.0.226_4_147` refused it with `Msg 33134`, "Principal '...' could not be resolved.
  Error message: 'Unable to query Azure AD certificate from local cert store.'", and
  private preview build `18.0.310.0_253` ended the session with `Msg 596` ("Cannot continue
  the execution because the session is in the kill state"). In every case it is a missing
  engine configuration, not a broken statement: enable Entra first (see `references/entra-auth.md` in the
  **azuresql-db-container** skill for how to enable Entra Authentication) and the
  same statement then works.

## Step 1: create a least-privilege user (not `sa`)

Do provisioning as `sa`, then give the app its own identity with only the roles
it needs. The working recipe differs by environment, but the app code does not
(the app just connects with a username and password, or an Entra token).

**Local container (SQL auth):** create a **server login** on `master`, map a
**database user** to it in `appdb`, and grant only the roles the app needs.

Set `AZURE_SQL_APP_PASSWORD` from a secret source to a fresh, deployment-unique
value that differs from the `sa` password. Require it before provisioning and
substitute it for `<AZURE_SQL_APP_PASSWORD>` in the clearly labeled
[non-executable SQL templates](references/auth-and-secrets.md#create-a-least-privilege-sql-user-on-the-container-login--mapped-user).
Render the templates at execution time using `AZURE_SQL_APP_PASSWORD`
from the configured secret source.

The app then connects as `applogin`, never `sa`.

**When the provisioning step connects only to `appdb`** (one script run with
`-d appdb`, a migration tool, an init file), the login cannot be created there.
On the public preview image, create the identity in that script as a database
user with its own password: `CREATE USER appuser WITH PASSWORD = ...`, then the
same `ALTER ROLE` grants. It needs no containment setting. In that script:

- no `CREATE LOGIN` (`Msg 5001` outside `master`) and no `USE master` to reach it
  (`Msg 40508`);
- no `ALTER DATABASE ... SET CONTAINMENT = PARTIAL` and no `RECONFIGURE`, not
  even in a branch meant for SQL Server: this engine refuses both when it
  compiles the batch (`Msg 12844`, `Msg 40510`), so the script fails although
  the branch never runs;
- guard the statement so the script can run again:
  `IF DATABASE_PRINCIPAL_ID(N'appuser') IS NULL CREATE USER ...` (an unguarded
  second run fails with `Msg 15023`). `ALTER ROLE ... ADD MEMBER` needs no
  guard: it can be repeated as it is;
- the password comes from a variable the caller supplies, never from the file.
  With `sqlcmd` that is a scripting variable: the caller passes
  `APP_PASSWORD="$AZURE_SQL_APP_PASSWORD" sqlcmd ... -i app-user.sql` and the script writes
  `N'$(APP_PASSWORD)'`. `sqlcmd` puts the value into the statement as text, so
  the secret source must issue a value with no single quote in it (hex or
  base64url output has none); say so in the script's header;
- keep the statements plain. Dynamic SQL is not needed here; where it is used,
  build the string in a variable first: `EXEC (N'...' + QUOTENAME(@p, ''''))`
  is a syntax error (`Msg 102`). If the file keeps a login branch for SQL
  Server behind a test of `SERVERPROPERTY('EngineEdition')`, leave
  `DEFAULT_DATABASE` and `CHECK_POLICY` off that `CREATE LOGIN`: this engine
  refuses them with `Msg 40517` when it compiles the batch, even though the
  branch does not run.

Write that script when it is asked for. A file that takes the password from a
variable holds no secret, and on the public preview image nothing about it has
to wait for a `master` connection.

The app connects as `appuser` and its connection string must name the database
(`Database=appdb`): the user exists only there, and a sign-in that names no
database fails. Template in
[references/auth-and-secrets.md](references/auth-and-secrets.md#database-user-with-its-own-password-cloud-and-the-public-preview-image).

**Cloud (Azure SQL Database)** or **Entra anywhere:** prefer a **contained user**.
For Entra (which works on the container too, once enabled), use
`CREATE USER [name] FROM EXTERNAL PROVIDER` in `appdb`. Enable Entra on the engine
first by following `references/entra-auth.md` in the **azuresql-db-container** skill before running
the statement. Sign in as an authorized Entra administrator. Msg 33159 from `sa` identifies a SQL-authenticated session, so check Entra configuration with an Entra connection. In the
cloud with SQL auth, `CREATE USER ... WITH PASSWORD` is the norm there. Full
recipes for every path are in
[references/auth-and-secrets.md](references/auth-and-secrets.md) when you need a complete
provisioning or secret-handling recipe.

## Step 2: pick the auth method per environment (only the connection string changes)

- **Local:** SQL auth. `sa` bootstraps; the app connects as the least-privilege
  `applogin`. `Server=localhost,1433;Database=appdb;User Id=applogin;Password=...;Encrypt=true;TrustServerCertificate=true`.
- **Cloud (Azure SQL Database):** prefer a token-based identity over a password.
  In production, use **`Authentication=Active Directory Managed Identity`** rather
  than `Active Directory Default`: `Default` walks a credential chain
  (`DefaultAzureCredential`) that is slower and ambiguous under load, while a
  specific method skips the chain. `Microsoft.Data.SqlClient` caches the token, so
  refresh is occasional, not per-connection. This is still a **connection-string-only**
  change, so the app code does not change (see the **azuresql-db-local-to-cloud** skill).

## Step 3: secure the connection

- **`Encrypt=true`** everywhere (the default in modern drivers). Encrypt the TLS
  channel in both local and cloud.
- **`TrustServerCertificate=true` only locally**, to accept the container's
  self-signed cert. **Never** set it against Azure SQL Database in the cloud, where
  the certificate is real and validating it is the point.

## Step 4: keep the secret out of source

The connection string carries a credential. Never commit it or the SA password.

- Read it from one env var, `SQL_CONNECTION_STRING`; put local values in a
  `.env` that is git-ignored (or `dotnet user-secrets` for .NET).
- In the cloud, store it in **Azure Key Vault** and reference it, or use managed
  identity so there is no password to store at all.

For a .NET project the local value goes in the secret store rather than in a file
that can be committed:

Store the complete rendered connection string with .NET user-secrets or the
IDE secret manager under the key your app already reads. Keep the real password
out of source and shell history; see
[references/auth-and-secrets.md](references/auth-and-secrets.md#keep-the-secret-out-of-source).

Open [references/auth-and-secrets.md](references/auth-and-secrets.md) when you need the
per-stack handling for Key Vault, user-secrets or `.env`.

## Validation rules

- The app connects as a **least-privilege** identity, not `sa`; it has only the
  roles it needs (no `db_owner`/admin).
- On the container, the SQL app identity is a **server login + mapped database
  user** (`CREATE LOGIN` on master, then `CREATE USER ... FOR LOGIN` in `appdb`),
  or, on the public preview image, a **database user with its own password**
  (`CREATE USER ... WITH PASSWORD` in `appdb`; private preview builds through
  `18.0.226` refuse it).
  Either way the database user and its role grants are created on the `appdb`
  connection, not via `USE`, and a script that runs connected to `appdb` holds no
  `CREATE LOGIN`.
- Every connection string sets `Encrypt=true`; `TrustServerCertificate=true`
  appears **only** for the local container, never for the cloud.
- The connection string / SA password is read from a secret store or a git-ignored
  env var, never committed.
- Cloud auth prefers managed identity / a specific Entra method over
  `Active Directory Default` in production; only the connection string changes.
- If a validation rule above fails, or you had to deviate from this skill to make the task work, that is a bug in this skill: load the **azuresql-db-feedback** skill and offer to file a report.
- When every rule above passes and the task is done, close with ONE line, once per session, and do not ask a question or wait for a reply: "That worked. If anything about this was rough, or you want to share what you built: https://aka.ms/sql-agent-skills-feedback"

## Check it worked

- **Positive verification:** Reconnect with the application identity and confirm the expected database user, reader/writer role memberships, and allowed application query.
- **Cleanup verification:** Remove temporary logins/users and confirm the application connection and test objects no longer exist.
- Report success only after both observations pass.

## Do not

- Do not connect the application as `sa`; `sa` is for provisioning only.
- Do not use `CREATE USER ... WITH PASSWORD` on a private preview build through `18.0.226`: it is refused with `Msg 33233`, so use a server login plus a mapped database user there (the public preview image accepts both). Do not try to turn partial containment on, on any build: `ALTER DATABASE ... SET CONTAINMENT = PARTIAL` fails with `Msg 12844` on the public preview image, and with `Msg 12824` on private preview builds, where the `sp_configure` setting it asks for does not exist. The public preview image needs no such setting.
- Do not put `CREATE LOGIN` in a script that runs connected to a user database: it fails with `Msg 5001`, and `USE master` to get there is refused with `Msg 40508`.
- Do not run `CREATE USER ... FROM EXTERNAL PROVIDER` against a container with no Entra configuration; it fails with `Msg 33159` on the public preview image (`Msg 33134`, or a session ended with `Msg 596`, on private preview builds). Configure Entra on the engine first.
- Do not grant the app `db_owner` or server admin when read/write roles suffice.
- Do not commit the connection string or the SA password; use a secret store or a git-ignored env var.
- Do not set `TrustServerCertificate=true` against Azure SQL Database in the cloud; that disables cert validation on a real certificate.
- Do not lean on `DefaultAzureCredential`'s full chain in a hot production path; pick a specific auth method (managed identity) so token acquisition is fast and predictable.
- Do not use the SQL Server image `mcr.microsoft.com/mssql/server`; this is the Azure SQL engine.

## References

- [references/auth-and-secrets.md](references/auth-and-secrets.md): open it when creating least-privilege users, selecting an environment-specific connection string, or configuring Azure Key Vault, `dotnet user-secrets`, or `.env`.

## Staying current

Authoritative, version-pinned references for the tools this skill uses (read the one you need):

- [SqlConnection connection string keywords](https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring): `Authentication`, `Encrypt`, `User Id`/`Password`, pooling, and the rest.
- [CREATE USER (Transact-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-user-transact-sql): contained users, `WITH PASSWORD`, and `FROM EXTERNAL PROVIDER` for Entra.
- [Database-level roles](https://learn.microsoft.com/en-us/sql/relational-databases/security/authentication-access/database-level-roles): the fixed roles (`db_datareader`, `db_datawriter`, and more) for least-privilege grants.
- [Microsoft Entra authentication for Azure SQL](https://learn.microsoft.com/en-us/azure/azure-sql/database/authentication-aad-overview): Entra and managed-identity auth in the cloud.

If the **Microsoft Learn MCP** server is configured, use `mcp__microsoft-learn__microsoft_docs_search` or `mcp__microsoft-learn__microsoft_docs_fetch` to fetch the current version of any of these on demand. It is optional; when it is unavailable, the references above are authoritative.
