# Existing pyodbc application

Install Microsoft ODBC Driver 18 for SQL Server in the application host or image, not in
the database. Use the [Windows installer](https://learn.microsoft.com/sql/connect/odbc/download-odbc-driver-for-sql-server),
[macOS instructions](https://learn.microsoft.com/sql/connect/odbc/linux-mac/install-microsoft-odbc-driver-sql-server-macos),
or [Linux image notes](odbc-driver-install-on-linux.md). Linux and macOS need a driver manager
(unixODBC). In the application's activated virtual environment:

```shell
python -m pip install pyodbc azure-identity
python -c "import pyodbc, sys; sys.exit(0 if 'ODBC Driver 18 for SQL Server' in pyodbc.drivers() else 'Driver 18 not registered')"
```

On a development machine, sign in to the correct tenant with `az login`. Set `SQL_SERVER`
to the trusted server FQDN, `SQL_DATABASE` to the target database, `SQL_EXPECT_LOGIN`
to the expected login and `SQL_EXPECT_USER` to its mapped database user (possibly a group).
For a portable passwordless smoke test:

```python
import os
import struct
from contextlib import closing

import pyodbc
from azure.identity import DefaultAzureCredential

server = os.environ["SQL_SERVER"]
database = os.environ["SQL_DATABASE"]
expected_login = os.environ["SQL_EXPECT_LOGIN"]
expected_user = os.environ["SQL_EXPECT_USER"]
connection_string = (
    "Driver={ODBC Driver 18 for SQL Server};"
    f"Server=tcp:{server},1433;Database={database};Encrypt=yes;TrustServerCertificate=no;"
)
with DefaultAzureCredential() as credential:
    token = credential.get_token("https://database.windows.net/.default").token
    data = token.encode("utf-16-le")
    token_struct = struct.pack("<I", len(data)) + data
    attrs = {1256: token_struct}  # SQL_COPT_SS_ACCESS_TOKEN
    with closing(pyodbc.connect(connection_string, attrs_before=attrs, timeout=15)) as conn:
        with closing(conn.cursor()) as cursor:
            cursor.execute(
                "SELECT DB_NAME(), SUSER_SNAME(), USER_NAME() WHERE DB_NAME() = ?",
                (database,),
            )
            row = cursor.fetchone()
            if row is None or (row[1], row[2]) != (expected_login, expected_user):
                raise SystemExit("Unexpected database, login or mapped user")
            print(f"database={row[0]} login={row[1]} user={row[2]}")
```

The four-byte prefix is the encoded **byte** length, not the character count. With a token,
omit `UID`, `PWD`, `Trusted_Connection` and `Authentication`; combining them can raise
`FA005`. Acquire a fresh token for new connections rather than caching this byte string
indefinitely. ODBC Driver 18's `ActiveDirectoryInteractive` keyword is Windows-only;
`ActiveDirectoryDefault` is not supported on any OS.

On a supported Azure host with a system-assigned managed identity, an alternative is to
append `Authentication=ActiveDirectoryMsi;` and call `pyodbc.connect(connection_string, timeout=15)`
**without** `attrs_before`, `UID` or Python token acquisition. Use the same query and cleanup.
For a user-assigned identity, the meaning of `UID` depends on the hosting service: check
the [ODBC Entra authentication table](https://learn.microsoft.com/sql/connect/odbc/using-azure-active-directory).
