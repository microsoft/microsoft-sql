# Authentication and companion packages

Keep the same identity and auth mechanism.

**7.0+:** MDS no longer pulls in Azure.Identity or MSAL. The built-in Entra providers moved to `Microsoft.Data.SqlClient.Extensions.Azure`.

| App uses | Action |
| --- | --- |
| `Authentication=Active Directory ...` or `SqlAuthenticationMethod.ActiveDirectory*` | For the selected 7.0 or later line's latest patch, verify the release/package requirements and add `Extensions.Azure` aligned to the resolved core package version. |
| SQL auth, `Integrated Security`, `AccessToken`/`AccessTokenCallback` | Don't add it. |
| Custom auth provider | Review its type and assembly references. Moved types are not forwarded. |

Don't add `Extensions.Abstractions` or `Internal.Logging` directly; they come in transitively. Don't force `SNI`, `Microsoft.SqlServer.Server`, or older Always Encrypted provider packages to the driver version.

Flag obsolete modes (for example, `ActiveDirectoryPassword` is `[Obsolete]` from 7.0). When crossing 3.0 from an earlier line, `User Id` for user-assigned managed identity means the client ID, not the object ID. Kerberos integrated auth and Entra integrated auth are not interchangeable. Never acquire tokens or connect during offline checks.

More: [wiki: security and authentication](https://github.com/dotnet/SqlClient/wiki/Migration-Security-and-Authentication).
