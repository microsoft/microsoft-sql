# Microsoft Entra ID authentication

Microsoft Entra ID authentication works on the Azure SQL Database container. Configure it
with the `MSSQL_AAD_*` environment variables and a mounted certificate. SQL
authentication (`sa`) remains the simple default for local development; use
Entra when you want closer parity with Azure SQL Database in the cloud.

For app registration, certificate creation, and Kubernetes deployments, follow
the Learn tutorial:
[Configure Microsoft Entra ID authentication for SQL Server on containers](https://learn.microsoft.com/sql/linux/security/authentication/container-kubernetes-microsoft-entra-deployment).

## Contents

- [Prerequisites](#prerequisites): what to have in place before you start.
- [Required environment variables](#required-environment-variables): the `MSSQL_AAD_*` set the engine reads at start.
- [Optional: bootstrap an Entra server admin at start](#optional-bootstrap-an-entra-server-admin-at-start): create the admin without a post-init `CREATE LOGIN`.
- [Example: enable Entra on start](#example-enable-entra-on-start): the full run command with the certificate mounted.
- [Verify](#verify): how to confirm the engine accepted the configuration.
- [Do not](#do-not): the mistakes that make this fail silently.

## Prerequisites

1. A Microsoft Entra application registration with a certificate uploaded.
2. A `.pfx` certificate file for the container (export password must be empty;
   a password-protected `.pfx` prevents the engine from starting). Protect the
   certificate with restrictive file permissions on the host (for example
   readable only by the account that mounts it).
3. Network reachability from the container to Microsoft Entra ID endpoints.

## Required environment variables

| Variable | Notes |
| --- | --- |
| `MSSQL_AAD_CLIENT_ID` | Application (client) ID of the registered Entra app. |
| `MSSQL_AAD_PRIMARY_TENANT` | Directory (tenant) ID. |
| `MSSQL_AAD_CERTIFICATE_FILE_PATH` | Path to the `.pfx` **inside** the container (for example `/var/opt/mssql/mssql-entra-id.pfx`). |

Mount the host `.pfx` read-only at that path.

## Optional: bootstrap an Entra server admin at start

Set all three to create an Entra login and grant it server admin when the
container starts. You then do not need a post-init `CREATE LOGIN` or
`sp_addsrvrolemember`.

| Variable | Notes |
| --- | --- |
| `MSSQL_AAD_SERVER_ADMIN_NAME` | Entra user UPN or group name (for example `user@contoso.com`). |
| `MSSQL_AAD_SERVER_ADMIN_TYPE` | `0` for an Entra user, `1` for an Entra group. |
| `MSSQL_AAD_SERVER_ADMIN_SID` | Object ID of that user or group (GUID). |

## Example: enable Entra on start

Replace the placeholders and the host path to your `.pfx`:

```bash
docker run -d --name sqldb \
  -e "ACCEPT_EULA=Y" \
  -e MSSQL_SA_PASSWORD \
  -e "MSSQL_AAD_CLIENT_ID=<client-id>" \
  -e "MSSQL_AAD_PRIMARY_TENANT=<tenant-id>" \
  -e "MSSQL_AAD_CERTIFICATE_FILE_PATH=/var/opt/mssql/mssql-entra-id.pfx" \
  -v /path/to/mssql-entra-id.pfx:/var/opt/mssql/mssql-entra-id.pfx:ro \
  -p "127.0.0.1:${HOST_PORT:-1433}:1433" \
  mcr.microsoft.com/mssql/azure-sql-db-server:latest
```

With optional admin bootstrap, add:

```bash
  -e "MSSQL_AAD_SERVER_ADMIN_NAME=user@contoso.com" \
  -e "MSSQL_AAD_SERVER_ADMIN_TYPE=0" \
  -e "MSSQL_AAD_SERVER_ADMIN_SID=00000000-0000-0000-0000-000000000000" \
```

Without the optional admin variables, connect as `sa` after the engine is ready
and create principals yourself.

For cloud parity, prefer a contained user in the user database (connect to
`appdb`, after it exists):

```sql
CREATE USER [my-app-identity] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [my-app-identity];
ALTER ROLE db_datawriter ADD MEMBER [my-app-identity];
```

For a server-scoped login (server admin path), run on a **master** connection.
It is server-scope; `CREATE LOGIN ... WITH PASSWORD` from a user-database connection
fails with `Msg 5001` ("User must be in the master database"):

```sql
CREATE LOGIN [user@contoso.com]
FROM EXTERNAL PROVIDER;
```

## Verify

Do not rely on "Entra enabled" or "certificate loaded" log lines alone; those
can appear even when Entra init then fails silently.

1. Confirm the authentication manager did **not** fail:

```bash
docker logs sqldb 2>&1 | grep -i "authentication manager initialization failed"
```

Expect no matches.

2. Functional check: on a **master** connection as `sa`, run
`CREATE LOGIN [some-principal] FROM EXTERNAL PROVIDER;` and **read the message text,
not only the number**. On a container with no `MSSQL_AAD_*` configuration at all, the
public preview image fails the statement with **Msg 33159**, "Principal '...' could not be
created. Only connections established with Active Directory accounts can create other
Active Directory users.", and keeps the session open. That text is about the session and
not about the configuration: the statement has to come from a connection that signed in
with Microsoft Entra ID. Private preview image tag `18.0.226_4_147` failed the statement
with **Msg 33134** and the detail `'Unable to query Azure AD certificate from local cert
store.'`, which names the missing certificate, and private preview build `18.0.310.0_253`
ended the session instead (**Msg 596**, "Cannot continue the execution because the
session is in the kill state"). On those builds, once Entra is configured, the
same statement resolves the principal or fails naming the principal rather than the
cert store. The number alone does not tell the two states apart, and 33134 does not mean
Entra is configured; the message text does. Use a real UPN or object name when you intend
to create the login.

## Do not

- Do not use a password-protected `.pfx`; leave the export password empty.
- Do not leave the host certificate world-readable; restrict file permissions.
- Do not confuse Entra with Windows Authentication / NTLM (those are out of
  scope for Azure SQL Database and for this container).
- Do not treat Entra as required for local work; `sa` SQL auth is still the
  pragmatic default. See `environment-variables.md` for the required start vars.
