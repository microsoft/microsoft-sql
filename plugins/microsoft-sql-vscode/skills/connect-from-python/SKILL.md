---
name: connect-from-python
description: "Connect a Python app to Azure SQL Database with mssql-python or pyodbc. Use for passwordless connections, managed identity, parameter binding, or an ODBC driver missing from a Python container. Use sqlalchemy-azure-sql for SQLAlchemy."
---
# Connect from Python

**Choose one driver.** For new direct Python connections, use Microsoft's `mssql-python`.
Keep `pyodbc` when the application or its ORM already depends on it. Do not change drivers
just to remove a password. For SQLAlchemy engine or dialect configuration, use
`sqlalchemy-azure-sql` instead.

## Before connecting

Use the application's virtual environment and a network path to the Azure SQL endpoint.
Confirm the fully qualified server name, target database and intended **database user** with
the application owner. The Entra principal (or its group) needs access in that database;
an Azure role assignment alone does not grant SQL access. Use `entra-id-auth` if provisioning
is missing. The read-only examples need no application tables, writes or server-state permissions.

Use trusted deployment settings for the endpoint and database. Require `Encrypt=yes` and
`TrustServerCertificate=no`; fix a certificate or hostname error rather than disabling validation.
Never log tokens, passwords or a complete connection string. A local SQL container without
Entra configured cannot validate the cloud identity flow.

## Install and test the selected path

- **New app: [mssql-python setup and smoke test](references/mssql-python.md).**
  Use Python 3.10+ and `python -m pip install mssql-python`. Import `mssql_python`; omit
  `Driver=`. Its native components are bundled, not all OS prerequisites: Windows wheels
  need no separate driver install, macOS needs OpenSSL, and Linux needs distribution-specific
  runtime libraries. Do **not** install `pyodbc`, unixODBC or `msodbcsql18` to run this check.
  For local development, sign in with `az login` and use `Authentication=ActiveDirectoryDefault`.
  On an Azure host with a managed identity, select `ActiveDirectoryMSI` explicitly.
- **Existing app: [pyodbc setup and smoke test](references/pyodbc.md).**
  For a Linux image missing the native driver, use the [ODBC install notes](references/odbc-driver-install-on-linux.md).
  Install Microsoft ODBC Driver 18 for SQL Server on the **application host** and install the
  Python packages. `pyodbc.drivers()` must list the name used in `Driver={...}`.
  `Authentication=ActiveDirectoryDefault` is not an ODBC Driver 18 keyword value: the driver
  rejects it before opening a socket. For a local credential chain, acquire a SQL access
  token in Python and pass it as a connection attribute; for hosted managed identity, ODBC
  also supports `Authentication=ActiveDirectoryMsi` directly. Do not combine the two modes.

## Verify the result

Run only the selected reference's example. Each binds an expected database name as a query
parameter, reads `DB_NAME()`, `SUSER_SNAME()` and `USER_NAME()`, and closes both cursor and
connection even on failure. Compare the returned login and mapped database user to the
intended identity; reaching the right database under a developer's account is not proof
that a deployed managed identity works. Repeat on the deployment host under its own identity.

For production code, bind application values the same way, keep connections short-lived,
and define transaction boundaries explicitly for writes. `with pyodbc.connect(...)` alone
manages a transaction but **does not close the connection**. Configure driver pooling before
the first connection. For `mssql-python`, call `mssql_python.pooling(max_size=25, idle_timeout=300)` before connecting. Later calls are ignored. If another pool owns the connections, set `pyodbc.pooling = False` before the first pyodbc connection. See `connect-to-azure-sql` for bounded retries.
