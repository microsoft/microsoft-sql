# Compatibility gates

A same-line patch still needs its crossed servicing notes; patches can change behavior. Read the sections that match the detected features, and record each item in [Change impact](change-impact.md).

## Frameworks and public contracts

Check both NuGet asset compatibility and the target line's documented runtime/OS support for every project and consumer. Exact equality with a package's lib TFM is not required: NuGet can select a compatible asset. Available target assets differ by driver line; verify the selected package's metadata.

- **.NET Standard library:** a compatible asset allows compilation, not a blanket compatibility guarantee. Check dependencies, APIs and real consuming applications.
- **Unsupported application runtime/OS:** blocker even if restore finds a compatible asset. Report a separately approved runtime upgrade or a still-supported compatible driver line; don't silently retarget or use an unsupported line.
- **Runtime lifecycle and servicing:** check the application's actual runtime against the current [.NET lifecycle](https://dotnet.microsoft.com/platform/support/policy/dotnet-core), latest servicing patch and OS policy. A driver's minimum TFM is not a promise that every matching runtime remains supported; a newer build SDK does not change the app's runtime.
- **Encrypt binary break:** MDS < 5.0 → 5.0+ changed `Encrypt` from bool to `SqlConnectionEncryptOption`. Precompiled libraries may need a rebuild; binding redirects don't fix it.
- **Public provider-specific signatures:** changing them needs approval and consumer checks.
- **Feature support:** SQLCLR context connections, LocalDB, FILESTREAM, distributed transactions, and UDT/spatial types need an exact runtime and OS check.

## Encryption default change

SDS and MDS < 4.0 default `Encrypt` to off. MDS 4.0+ defaults to on (`Mandatory` from 5.0), and `TrustServerCertificate` stays false. Keep the secure default. For each connection string without `Encrypt`, flag the risk: servers without a trusted certificate that matches the host name will fail the handshake. Identify these caller-owned follow-ups without changing deployment settings:

1. Use a trusted certificate and the correct host name (or `HostNameInCertificate` for an alias).
2. Where the selected line and encryption mode support it, assess certificate pinning with `ServerCertificate` against the exact documentation.

`TrustServerCertificate=True` bypasses certificate validation; `Encrypt=False` (or `Optional`) allows plaintext. These are security regressions, not migration fixes. Do not apply them. Report blocked certificate or encryption checks for an owner decision.

## Behavior differences (SDS → MDS)

| Area | Difference |
| --- | --- |
| Nullable rowversion | Returns `DBNull`, not an empty byte array. |
| Decimal scale | Rounds instead of truncating. |
| `DbType.Time` / `DbType.Date` | Use `TimeSpan` for Time; Date truncates `DateTime`. |
| Connection strings | MDS builders can emit spaced keywords (`Application Intent`) that SDS rejects. Map keyword names; never strip spaces globally. |
| Exceptions | SDS `SqlException` handlers don't catch MDS exceptions. |

The legacy switches `LegacyRowVersionNullBehavior` and `TruncateScaledDecimal` are process-wide. Use them only with approval, set them before first use, and record an owner. Keep `GetSchemaTable` null handling.

## Deployment

Deploy the full published output, not swapped DLLs. Single-file, trimming, AOT, and containers need tests on the published artifact. Moving from .NET Framework to modern .NET is a separate approved change (ICU vs NLS, trust stores, integrated auth).

More: [wiki: runtime](https://github.com/dotnet/SqlClient/wiki/Migration-Runtime-and-Compatibility), [wiki: rollout](https://github.com/dotnet/SqlClient/wiki/Migration-Deployment-and-Rollout).
