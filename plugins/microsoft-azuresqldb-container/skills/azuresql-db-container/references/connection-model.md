# Connection model: master vs user database

The single most common source of failures. Read this before connecting an app.

## Three facts

1. **The engine does NOT auto-create databases on connect.** Connecting with
   `Database=appdb` when `appdb` does not exist fails. You must create it first
   on a `master` connection.
2. **Select the database in the connection string, not with `USE`.** `USE`
   cannot switch databases here. Naming another database returns `Msg 40508`
   ("USE statement is not supported to switch between databases. Use a new
   connection to connect to a different database."), from a user-database
   session and from a `master` connection alike, exactly as in Azure SQL
   Database in the cloud. Always select the target database in
   the connection string (`Database=appdb`, or `-d appdb` for sqlcmd). The fix is
   always to set the target database in the connection, never in a statement.
3. **A `master` connection is for provisioning only.** `CREATE DATABASE`,
   `DROP DATABASE` and `CREATE LOGIN` run there (`CREATE LOGIN` anywhere else
   returns `Msg 5001`, "User must be in the master database"). A `master`
   connection cannot reach into a user database: `USE appdb` returns
   `Msg 40508` there too, and a three-part name such as `appdb.dbo.Orders`
   returns `Msg 40515`. (`BACKUP`/`RESTORE` are
   not supported in any session and return `Msg 40510`; Azure SQL Database
   in the cloud likewise does not support them.) Never develop or validate
   against `master`; use it only to provision, then connect
   directly to the user database.

## Provision-then-connect workflow

### Step 1: connect to master and create the database

```bash
export MSYS_NO_PATHCONV=1
SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}" docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -Q "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'appdb') CREATE DATABASE appdb;"
```

When no `-d` is given, sqlcmd connects to `master`. This is provisioning, so
that is correct here.

The guard reads `sys.databases` on purpose. On a `master` connection of this
engine `DB_ID('appdb')` returns `NULL` even when `appdb` exists (Azure SQL
Database in the cloud does the same), and so do `DB_NAME(<its id>)` and
`DATABASEPROPERTYEX('appdb', 'Status')`. The SQL Server habit
`IF DB_ID('appdb') IS NULL CREATE DATABASE appdb;` therefore creates the
database the first time and fails every time after that with `Msg 1801`
("Database 'appdb' already exists. Choose a different database name."),
which stops a readiness loop, a Compose init service or a start script on
its second run. `sys.databases` on `master` lists every user database.

### Step 2: connect to the user database for real work

```bash
export MSYS_NO_PATHCONV=1
SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}" docker exec -e SQLCMDPASSWORD "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -d appdb -Q "SELECT DB_NAME() AS CurrentDatabase;"
```

`-d appdb` selects the database at connect time. `DB_NAME()` returns `appdb`.

### Step 3: apps connect with Database=appdb

Apps must include `Database=appdb` in the connection string. They should never
issue `USE`. See `connect-and-query.md` for the full connection string.

## Seeding pattern (never USE)

The image does not auto-run `/docker-entrypoint-initdb.d/*.sql`. Seed explicitly
after provisioning, and target the database with `-d appdb`, not `USE`:

```bash
export MSYS_NO_PATHCONV=1
# 1. provision appdb on master (see Step 1)
# 2. seed it by selecting appdb in the connection
SQLCMDPASSWORD="${MSSQL_SA_PASSWORD:?Set and export MSSQL_SA_PASSWORD}" docker exec -e SQLCMDPASSWORD -i "${CONTAINER_NAME:-sqldb}" /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -b \
  -d appdb -i /path/in/container/seed.sql
```

Write `seed.sql` as plain DDL/DML with NO `USE appdb;` line at the top. The
database is already selected by `-d appdb`.

## Validation rules

- Before any app connects, confirm on `master` that `sys.databases` lists
  `appdb` (`SELECT name FROM sys.databases WHERE name = N'appdb'`). Do not
  test `DB_ID('appdb')` there: it is `NULL` on a `master` connection even
  when the database exists.
- A correct user-database session returns `appdb` from `SELECT DB_NAME()`.
- A seed script contains no `USE` statement.

## Do not

- Do not guard `CREATE DATABASE` with `DB_ID('appdb') IS NULL`; the second run
  fails with `Msg 1801`. Test `sys.databases`.
- Do not assume a database appears just because you put it in the connection
  string.
- Do not use `USE appdb;` anywhere; every session that is not already in
  `appdb` rejects it with `Msg 40508`, a `master` connection included,
  exactly as in Azure SQL Database in the cloud.
- Do not run application workloads on the `master` connection.
- Do not rely on an init/seed directory.
