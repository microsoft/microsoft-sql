# Change impact

Every upgrade gets an impact list. The caller should see each crossed change, whether it affects their app, and what was done about it.

## Build the list

1. **Range.** Take every release between the installed and selected versions, including patches of both lines. For SDS → MDS, start from [SDS migration](sds-migration.md) and [behavior differences](compatibility.md#behavior-differences-sds--mds), then add the MDS releases up to the target.
2. **Read.** In each crossed [release note](https://github.com/dotnet/SqlClient/tree/main/release-notes), read **Breaking Changes**, **Changed**, **Removed**, **Deprecated**, and any item marked *Breaking* or *Impact* under other headings. Some breaks are listed only under "Removed".
3. **Map.** Search code, config, connection strings, and packaging for each item. Record where it is used, or the search that shows it isn't.
4. **Classify and act.**

| Category | Example | Action |
| --- | --- | --- |
| **Compile break** | Moved or renamed type, removed API | Apply the mechanical fix if it keeps behavior; otherwise ask. |
| **Binary break** | `Encrypt` bool → `SqlConnectionEncryptOption` (5.0) | Rebuild dependent libraries; flag prebuilt ones. |
| **Runtime behavior** | Removed `Type System Version=SQL Server 2000` throws on open (7.1) | Flag with location; fix only with approval if it changes results. |
| **Security default** | `Encrypt` on by default (4.0) | Keep the secure default; flag affected connections. |
| **Deprecation** | `ActiveDirectoryPassword` is `[Obsolete]` (7.0) | Report the new warning; don't suppress it or switch auth without approval. |
| **Dependency or packaging** | Entra providers moved to `Extensions.Azure` (7.0) | Required when the app uses the moved feature (any `Authentication=Active Directory*`): add the companion aligned to the core version; report removed transitive packages. |
| **Incompatible design** | SQLCLR context connection, public SDS types, unsupported runtime | Leave unchanged; report a **blocker** with options. |
| **Not applicable** | Feature not used | List it once with the search evidence. |

Examples show the line where the change landed; always confirm against the notes you read.

## Crossing into 8.0

- Check the runtime first. Modern .NET needs .NET 10 or later. For .NET Framework, verify the supported target and binding redirects separately.
- TCP connections default to `MultiSubnetFailover=true`. Check any dependency on the old default and test failover.
- Match installed companion package versions. Azure Attestation (`Attestation Protocol=AAS`) requires `Microsoft.Data.SqlClient.Extensions.Azure` even with SQL authentication.

## Report

Lead the hand-off with this table, most severe first. Write one row per crossed change: the release-note fact, the matching project usage, the action or approval needed, and who verifies it. If the app uses the changed feature, say so plainly; don't make a required action conditional. Don't bury breaking or behavior changes in a general summary.

```text
| Change (version, source) | Category | Where used | Action taken / decision needed | Caller check / owner | Status |
```

If notes are unavailable, mark impact review **blocked**. Don't infer "no breaking changes" from a successful build.
