# Native ODBC: debug the runtime image, not the successful build

A C binary that linked against `-lodbc` proved it found the **driver manager**. It did
not prove the final image contains Microsoft's driver, its registration, or its shared
library dependencies. If `SQLDriverConnect` reports that it cannot open the library,
don't change the Azure firewall. From the running image and app identity, compare the
registered driver name and library path with the name requested by the app. A driver
installed only in a build stage cannot serve the runtime.

Read the diagnostic records on the failing ODBC handle, not just the first SQLSTATE.
If the library loads but login now fails, that's a different stage. A bound integer
round trip with `SELECT CAST(? AS int), DB_NAME(), USER_NAME()` tests the actual client
without requiring a production table.

[Native build requirements](https://learn.microsoft.com/sql/connect/odbc/develop-cpp-applications) ·
[ODBC Entra modes and token rules](https://learn.microsoft.com/sql/connect/odbc/using-azure-active-directory)
