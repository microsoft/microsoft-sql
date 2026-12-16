# SDS → MDS conversion

Use this only for a provider migration. Find all SDS usage: usings (including global and aliases), fully qualified names, catch blocks, reflection strings, config, and public signatures. Check the mappings against the [porting sheet](https://github.com/dotnet/SqlClient/blob/main/porting-cheat-sheet.md).

| SDS | MDS |
| --- | --- |
| `System.Data.SqlClient.*` | `Microsoft.Data.SqlClient.*` |
| `System.Data.Sql.SqlNotificationRequest`, `SqlDataSourceEnumerator` | `Microsoft.Data.Sql.*` |
| `System.Data.SqlTypes.SqlFileStream` | `Microsoft.Data.SqlTypes.SqlFileStream` |
| `System.Data.OperationAbortedException` | `Microsoft.Data.OperationAbortedException` |
| `Microsoft.SqlServer.Server.SqlDataRecord`, `SqlMetaData` | `Microsoft.Data.SqlClient.Server.*` |

Keep `SqlDbType`, `System.Data.Common`, the other `System.Data.SqlTypes` types, and the UDT attributes and `IBinarySerialize` in `Microsoft.SqlServer.Server`. SDS and MDS objects (connections, commands, transactions, exceptions) don't mix. A consumer that casts to SDS breaks. Changing exported APIs needs approval.

## Provider factories

Register the factory only if the app looks it up through `DbProviderFactories`. On modern .NET:

```csharp
System.Data.Common.DbProviderFactories.RegisterFactory(
    "Microsoft.Data.SqlClient",
    Microsoft.Data.SqlClient.SqlClientFactory.Instance);
```

On .NET Framework, merge this into the existing config without creating duplicates:

```xml
<system.data>
  <DbProviderFactories>
    <remove invariant="Microsoft.Data.SqlClient" />
    <add name="Microsoft SqlClient Data Provider"
         invariant="Microsoft.Data.SqlClient"
         description="Microsoft SqlClient Data Provider for SQL Server"
         type="Microsoft.Data.SqlClient.SqlClientFactory, Microsoft.Data.SqlClient" />
  </DbProviderFactories>
</system.data>
```

Update `providerName` and config transforms. ORM invariants differ from ADO.NET invariants. EF6 needs a [provider swap](https://learn.microsoft.com/ef/ef6/what-is-new/microsoft-ef6-sqlserver), which requires approval. EF Core follows its own provider package.

More: [wiki: code and APIs](https://github.com/dotnet/SqlClient/wiki/Migration-Code-and-APIs).
