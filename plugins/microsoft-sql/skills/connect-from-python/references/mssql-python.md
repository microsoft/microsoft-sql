# First-party mssql-python

Use a supported Python 3.10+ interpreter in an activated virtual environment. For pip wheels,
Windows needs no additional driver install. On macOS run `brew install openssl`. On Linux,
install the native runtime libraries for the base image first:

| Distribution | Runtime packages |
|---|---|
| Debian / Ubuntu | `libltdl7 libkrb5-3 libgssapi-krb5-2` |
| RHEL / Fedora | `libtool-ltdl krb5-libs` |
| Alpine | `libltdl krb5-libs libstdc++` |

```shell
python -m pip install mssql-python
python -c "from mssql_python import connect"
```

Set `SQL_SERVER` to the trusted server FQDN without a protocol or port, `SQL_DATABASE` to
the database name, `SQL_EXPECT_LOGIN` to the expected login and `SQL_EXPECT_USER` to its mapped
database user (possibly a group). Locally, sign in to the correct tenant with `az login`. Run:

```python
import os
from contextlib import closing
from mssql_python import connect

server = os.environ["SQL_SERVER"]
database = os.environ["SQL_DATABASE"]
expected_login = os.environ["SQL_EXPECT_LOGIN"]
expected_user = os.environ["SQL_EXPECT_USER"]
connection_string = (
    f"Server=tcp:{server},1433;Database={database};"
    "Encrypt=yes;TrustServerCertificate=no;Authentication=ActiveDirectoryDefault;"
)
with closing(connect(connection_string)) as conn, closing(conn.cursor()) as cursor:
    cursor.execute(
        "SELECT DB_NAME(), SUSER_SNAME(), USER_NAME() WHERE DB_NAME() = ?",
        (database,),
    )
    row = cursor.fetchone()
    if row is None or (row[1], row[2]) != (expected_login, expected_user):
        raise SystemExit("Unexpected database, login or mapped user")
    print(f"database={row[0]} login={row[1]} user={row[2]}")
```

For an Azure deployment, change the authentication value to `ActiveDirectoryMSI`.
Omit `UID` for system-assigned identity; for a user-assigned identity specify its client
ID in `UID`. Run the same check with the expected deployed principal. Do not copy the
developer's CLI sign-in into the image. No `pyodbc` import or driver enumeration applies here.

Microsoft Learn: [Installation and platform prerequisites](https://learn.microsoft.com/sql/connect/python/mssql-python/installation),
[Azure SQL passwordless quickstart](https://learn.microsoft.com/azure/azure-sql/database/azure-sql-python-quickstart),
[Entra authentication](https://learn.microsoft.com/sql/connect/python/mssql-python/entra-authentication),
[query parameters](https://learn.microsoft.com/sql/connect/python/mssql-python/executing-queries).
