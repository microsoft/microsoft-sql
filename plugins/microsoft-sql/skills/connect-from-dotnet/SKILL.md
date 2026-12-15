---
name: connect-from-dotnet
description: "Connect a .NET app to Azure SQL Database with Microsoft.Data.SqlClient. Use for passwordless login, missing Entra providers, connection pooling, and parameterized ADO.NET queries. For EF Core, use ef-core-azure-sql."
---

# Connect from .NET

## Resolve the provider in the application

Use `Microsoft.Data.SqlClient` for new code. Restore the **startup project** and inspect the framework you run, not the whole solution. Substitute your project and target framework:

```shell
dotnet restore Worker.csproj
dotnet list Worker.csproj package --framework net10.0 --include-transitive
```

Read the resolved `Microsoft.Data.SqlClient` version. From 7.0, the driver's built-in `Active Directory ...` modes also require `Microsoft.Data.SqlClient.Extensions.Azure`. If absent, add the exact resolved driver version of the extension to that project and rebuild. SQL password authentication and an application supplying its own `AccessTokenCallback` or `AccessToken` do not need this extension just to connect.

On modern .NET, SqlClient 8.0 requires .NET 10 or later. A .NET 8 or 9 project can build successfully and still throw `PlatformNotSupportedException` at run time. Keep those apps on the latest supported 7.1 patch until retargeting. See the [driver lifecycle](https://learn.microsoft.com/sql/connect/ado-net/sqlclient-driver-support-lifecycle).

For example, for a .NET 10 worker using SqlClient 8.0.0 with a built-in Entra mode:

```shell
dotnet add Worker.csproj package Microsoft.Data.SqlClient.Extensions.Azure --version 8.0.0
```

`Azure.Identity` might already be present for an unrelated Azure SDK. Its presence or the number of transitive packages does **not** prove a SqlClient provider is registered. For a built-in Entra mode, check the actual registration inside the running app before opening a connection:

```csharp
var mode = new SqlConnectionStringBuilder(connectionString).Authentication;
if (SqlAuthenticationProvider.GetProvider(mode) is null)
    throw new InvalidOperationException($"No SqlClient provider for {mode}.");
```

The login exchange needs that provider at `OpenAsync`, not at compile time. If it is missing, changing Entra modes or granting database roles won't fix it. Conversely, a local container without Entra configured can reject login before provider lookup; error 18456 alone does not diagnose a missing package.

## Configure login

Use deployment configuration for the server and database. For an Azure host with a system-assigned managed identity:

```text
Server=tcp:<server>.database.windows.net,1433;Database=<database>;Authentication=Active Directory Managed Identity;Encrypt=True;TrustServerCertificate=False;Connect Timeout=30;
```

For a user-assigned identity on current drivers, add `User Id=<identity-client-id>` (not its object ID). For local development, sign in with a supported developer tool and use `Active Directory Default`. Ensure the endpoint is reachable and the identity has a user in the intended database with only the permissions the app needs. Fix certificate trust or hostname errors rather than bypassing validation. Never log tokens, passwords or the full connection string.

## Verify as the application

Run this read-only operation with the application's connection string and independently expected database name. Bind values with a named parameter and matching SQL type; do not interpolate input into SQL.

```csharp
using System.Data;
using Microsoft.Data.SqlClient;

static async Task<string> CheckAsync(string connectionString, string expectedDatabase,
                                     CancellationToken ct)
{
    await using var db = new SqlConnection(connectionString);
    await db.OpenAsync(ct);
    using var cmd = db.CreateCommand();
    cmd.CommandText = "SELECT DB_NAME(), USER_NAME() WHERE DB_NAME() = @expected;";
    cmd.Parameters.Add("@expected", SqlDbType.NVarChar, 128).Value = expectedDatabase;
    await using var row = await cmd.ExecuteReaderAsync(ct);
    if (!await row.ReadAsync(ct))
        throw new InvalidOperationException("Connected to an unexpected database.");
    return $"{row.GetString(0)}: {row.GetString(1)}";
}
```

Compare the returned database and effective database user to the deployment expectation. This needs no table or DMV permissions and does not attest to TLS settings. Dispose each reader, command and connection; pooling reuses the underlying connection. Keep the connection string stable and reuse one callback instance if supplying tokens.

See [mode and keyword details](references/entra-modes-and-connection-keywords.md). For retry policy and pool sizing, use `connect-to-azure-sql`; for principal provisioning, use `entra-id-auth`.
