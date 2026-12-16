# Windows OLE DB: installed is not selected

If an upgrade leaves behavior unchanged, inspect the **provider requested by the
calling process** before editing certificate settings. Versions 18 and 19 can coexist:
`MSOLEDBSQL` still selects 18; `MSOLEDBSQL19` selects 19. A successful test from a
64-bit utility doesn't establish registration for a 32-bit Office or service process.
Use the application's bitness and provider identifier to distinguish “not registered”
from a later TLS negotiation failure.

For `OleDbCommand`, a one-parameter smoke test can hide a binding bug: `?` markers bind
in collection order, not by parameter name. If porting from SqlClient, test two
different values and check their returned order before trusting an update.

[OLE DB version differences](https://learn.microsoft.com/sql/connect/oledb/major-version-differences) ·
[OleDbCommand parameter order](https://learn.microsoft.com/dotnet/api/system.data.oledb.oledbcommand.parameters)
