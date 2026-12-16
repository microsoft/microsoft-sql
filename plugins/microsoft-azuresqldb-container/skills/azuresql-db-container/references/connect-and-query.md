# Connect and query

How to connect with sqlcmd (host and in-container) and the standardized
connection strings for drivers, ORMs, and VS Code. Every example assumes `appdb`
was already provisioned (see `connection-model.md`).

## Contents

- sqlcmd in the container
- sqlcmd from the host
- Standard connection string
- Driver / ORM connection strings
- VS Code MSSQL
- Validation rules
- Do not

## sqlcmd in the container

The image ships sqlcmd at `/opt/mssql-tools18/bin/sqlcmd`, so the host does not
need sqlcmd installed. Prefer this form when sqlcmd is not on the host (or to
avoid a dependency at all). Use `-C` to trust the self-signed certificate and
`-b` so a SQL error sets the exit code.

```bash
export MSYS_NO_PATHCONV=1
SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}" docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -d appdb -Q "SELECT DB_NAME() AS db, SERVERPROPERTY('EngineEdition') AS EngineEdition;"
```

## sqlcmd from the host

Use `127.0.0.1,PORT` with the published port printed by the start recipe.
ODBC clients (including ODBC `sqlcmd` and pyodbc) can resolve `localhost` to the
machine's address instead of the loopback address where Docker published the port.

```bash
SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}" sqlcmd -S "127.0.0.1,${HOST_PORT:?Set HOST_PORT to the published host port}" -U sa -C -b \
  -d appdb -Q "SELECT SERVERPROPERTY('Edition') AS Edition;"
```

Expect `SQL Azure`.

## Standard connection string

Standardize on this shape everywhere: `Server=`, `Database=`, `User Id=`,
`Password=`, and `TrustServerCertificate=true`. The long keyword spelling is
house style, so every example in this collection reads the same way. `Uid=` and
`Pwd=` are documented SqlClient synonyms, so a string that uses them still works.

```
Server=localhost,<HOST_PORT>;Database=appdb;User Id=sa;Password=<sa-password>;TrustServerCertificate=true
```

`<sa-password>` is the `MSSQL_SA_PASSWORD` you started the container with; fill it in from the
environment, never as a literal committed with the code.

Apps read this from a single `SQL_CONNECTION_STRING` env var (see
`environment-variables.md`).

## Driver / ORM connection strings

All target `appdb`, which must already exist.

| Stack | Connection string / config |
| --- | --- |
| ADO.NET / EF Core (SqlClient) | `Server=localhost,<HOST_PORT>;Database=appdb;User Id=sa;Password=<sa-password>;TrustServerCertificate=true` |
| Go (microsoft/go-mssqldb) | `sqlserver://sa:<sa-password>@localhost:<HOST_PORT>?database=appdb&TrustServerCertificate=true` |
| Python (pyodbc, ODBC 18) | `Driver={ODBC Driver 18 for SQL Server};Server=127.0.0.1,<HOST_PORT>;Database=appdb;Uid=sa;Pwd=<sa-password>;TrustServerCertificate=yes` |
| Python (pymssql) | `pymssql.connect(server="localhost", port=int(os.environ["HOST_PORT"]), user="sa", password=os.environ["MSSQL_SA_PASSWORD"], database="appdb")` |
| Node.js (mssql / tedious) | `{ server: "localhost", port: Number(process.env.HOST_PORT), user: "sa", password: process.env.MSSQL_SA_PASSWORD, database: "appdb", options: { trustServerCertificate: true } }` |
| JDBC | `jdbc:sqlserver://localhost:<HOST_PORT>;databaseName=appdb;user=sa;password=<sa-password>;trustServerCertificate=true` |

Note: ODBC is a different connection string grammar with its own keyword set, and
that set uses `Uid`/`Pwd`. Keep an ODBC string in ODBC form. For the .NET-style
string and the `SQL_CONNECTION_STRING` convention, prefer the long keywords.

## VS Code MSSQL

The MSSQL extension's GitHub Copilot integration works against the container
today (for example writing SQL from natural language or opening the schema
designer): https://aka.ms/vscode-mssql-copilot-docs. Add a connection with:

- Server: `localhost,<value of HOST_PORT>`
- Database: `appdb`
- Authentication: SQL Login
- User: `sa`
- Password: value of `MSSQL_SA_PASSWORD`
- Trust server certificate: enabled

## Validation rules

- Every connection names `appdb`; none rely on a default of `master` for app
  work.
- A health query returns `EngineEdition = 5` and `Edition = SQL Azure`.
- No client issues `USE`.

## Do not

- Do not mix ODBC and .NET keyword forms in one string. In the standardized
  .NET-style string and in `SQL_CONNECTION_STRING`, prefer `User Id=`/`Password=`.
- Do not omit `TrustServerCertificate=true` (the cert is self-signed).
- Do not connect to a database before provisioning it.
