# Target selection and doc lookups

Sources: the Learn lifecycle page decides support, NuGet decides what exists and its TFMs, and release notes decide behavior. Don't infer support from dates, cache contents, or branch names.

- **Release-line references:** use Major.Minor notation for MDS, not hardcoded patch numbers.
- **Requested line:** verify and select its latest supported stable patch.
- **Exact target already approved and verified:** carry it through unchanged. Don't turn it back into a line choice or ask again for evidence the caller already gave. Ask again only when current evidence conflicts.
- **Exact older patch requested:** explain the latest-patch policy and ask to use the current patch of that line; don't silently override an explicit pin.
- **Newer supported install:** keep its line and check whether it needs the latest servicing patch.
- **Unsupported or preview target:** ask for a supported one.
- **Mixed lines:** align them on one target, or explain why they can't be aligned.
- **Conflicting or unavailable evidence:** stop and ask. Approval doesn't make a version supported.

Record the selected line, the reason, the source URL and date, and the TFM evidence.
At execution time, resolve the full latest patch version from current package
metadata, pin that concrete version in the existing owner and verify the restored
graph matches it. Major.Minor notation in guidance is not a floating package pin.

## Lookups

| Need | Query |
| --- | --- |
| Support | `microsoft_docs_search(query="SqlClient driver support lifecycle")` |
| Project or deploy issue | `microsoft_docs_search(query="Microsoft.Data.SqlClient <project-style> <runtime>")` |
| Authentication | `microsoft_docs_search(query="Microsoft.Data.SqlClient <line> <auth-mode>")` |
| Error | `microsoft_docs_search(query="Microsoft.Data.SqlClient <error> <runtime>")` |
| API sample | `microsoft_code_sample_search(query="Microsoft.Data.SqlClient <API>", language="csharp")` |

If MCP is unavailable, use an approved, version-pinned `mslearn` CLI (`npx @microsoft/learn-cli@<version>`):

| MCP tool | CLI |
| --- | --- |
| `microsoft_docs_search(query: "...")` | `mslearn search "..."` |
| `microsoft_code_sample_search(query: "...", language: "...")` | `mslearn code-search "..." --language ...` |
| `microsoft_docs_fetch(url: "...")` | `mslearn fetch "..."` |
