# Microsoft Entra ID modes and connection string keywords

Use these `Microsoft.Data.SqlClient` settings when the basic connection example does not fit the host.

- [Authentication modes](#authentication-modes)
- [Encryption keywords](#encryption-keywords)
- [Pooling and connection keywords](#pooling-and-connection-keywords)

## Authentication modes

Built-in Entra modes for the `Authentication` keyword. On 7.0 and later these require the
Azure extension, which automatically registers the providers. `Sql Password` is not an Entra mode.

| Value | From | Use it for |
|---|---|---|
| `Active Directory Managed Identity` or `Active Directory MSI` | 2.1.0 | An Azure-hosted workload. The production mode |
| `Active Directory Default` | 3.0.0 | Development machines and CI, where the credential varies |
| `Active Directory Workload Identity` | 5.2.0 | A federated identity on a Kubernetes-style host |
| `Active Directory Service Principal` | 2.0.0 | A registered app, client id in `User Id`, secret in `Password` |
| `Active Directory Interactive` | 1.0 (.NET Framework), 2.0 across targets | A person at a browser, with multifactor authentication |
| `Active Directory Device Code Flow` | 2.1.0 | A host with no browser. Raise `Connect Timeout` for the sign-in |
| `Active Directory Integrated` | 1.0 (.NET Framework), 2.0 across targets | A domain-joined client configured for integrated authentication |
| `Active Directory Password` | 1.0 | Nothing. Deprecated, and obsolete in 7.0 |

`Active Directory Default` walks a chain of credential providers on every first connection, failing
ones first, so it costs latency a production workload has no reason to pay.

## Encryption keywords

| Keyword | Default | Notes |
|---|---|---|
| `Encrypt` | `True` from version 4.0. `False` in 3.x and earlier | Values in 5.0 and later: `true`/`mandatory`, `false`/`optional`, and `strict` for TDS 8.0 |
| `TrustServerCertificate` | `False` | With `Encrypt=Strict` it is ignored and treated as false |
| `HostNameInCertificate` | not set | Available from 5.0, for when the certificate name differs from the data source |

## Pooling and connection keywords

The defaults `SqlConnectionStringBuilder` reports on 7.0.

| Keyword | Default |
|---|---|
| `Pooling` | `True` |
| `Max Pool Size` | 100 |
| `Min Pool Size` | 0 |
| `Connect Timeout` | 15 |
| `Load Balance Timeout` | 0 |
| `Multiple Active Result Sets` | `False` |
| `Connect Retry Count` | 1 |
| `Connect Retry Interval` | 10 |

`Connect Retry Count` and `Connect Retry Interval` are idle-connection resiliency inside the driver.
The builder reports the library default; from version 5 the effective default is raised for Azure SQL
Database endpoints and again for serverless ones, so read the current number from
[SqlConnection.ConnectionString](https://learn.microsoft.com/dotnet/api/microsoft.data.sqlclient.sqlconnection.connectionstring)
rather than from the builder.

## Microsoft Learn

- [Microsoft Entra authentication](https://learn.microsoft.com/sql/connect/ado-net/sql/azure-active-directory-authentication)
- [List resolved packages for a framework](https://learn.microsoft.com/dotnet/core/tools/dotnet-package-list)
- [Encryption and certificate validation](https://learn.microsoft.com/sql/connect/ado-net/encryption-and-certificate-validation)
- [Add typed SqlCommand parameters](https://learn.microsoft.com/dotnet/api/microsoft.data.sqlclient.sqlparametercollection.add)
- [USER_NAME returns the database user in the current context](https://learn.microsoft.com/sql/t-sql/functions/user-name-transact-sql)
