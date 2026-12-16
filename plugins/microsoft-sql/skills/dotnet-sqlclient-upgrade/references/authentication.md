# Authentication and companion packages

Keep the same identity and auth mechanism.

**7.0+:** MDS no longer pulls in Azure.Identity or MSAL. The built-in Entra providers moved to `Microsoft.Data.SqlClient.Extensions.Azure`.

| App uses | Action |
| --- | --- |
| `Authentication=Active Directory ...` or `SqlAuthenticationMethod.ActiveDirectory*` | For the selected 7.0 or later line's latest patch, verify the release/package requirements and add `Extensions.Azure` aligned to the resolved core package version. |
| SQL auth, `Integrated Security`, `AccessToken`/`AccessTokenCallback` | No extension is needed for that login alone. On 8.0, `Attestation Protocol=AAS` still requires matching `Extensions.Azure`. |
| Custom auth provider | Review its type and assembly references. Since 7.0.1 the five `SqlAuthentication*` abstractions are forwarded. `ActiveDirectoryAuthenticationProvider` moved to `Extensions.Azure` without forwarding. |

Don't add `Extensions.Abstractions` or `Internal.Logging` directly; they come in transitively. On 8.0 align installed `AlwaysEncrypted.AzureKeyVaultProvider` and Azure extension packages with the driver version. Resolve `SNI` and `Microsoft.SqlServer.Server` independently.

Flag obsolete modes (for example, `ActiveDirectoryPassword` is `[Obsolete]` from 7.0). When crossing 3.0 from an earlier line, `User Id` for user-assigned managed identity means the client ID, not the object ID. Kerberos integrated auth and Entra integrated auth are not interchangeable. Never acquire tokens or connect during offline checks.

More: [wiki: security and authentication](https://github.com/dotnet/SqlClient/wiki/Migration-Security-and-Authentication).
