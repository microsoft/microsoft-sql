# Pooling and retry for Azure SQL Database

## Contents

- [.NET](#net-microsoftdatasqlclient-and-ef-core)
- [Node.js](#nodejs-mssql-with-tedious)
- [Python](#python-pyodbc-with-microsoft-odbc-driver-18)
- [Uncertain writes](#write-boundary-loss-of-commit-acknowledgement)

These are **read** examples. [Provision `appdb` and its app user first](../SKILL.md#start-the-container-and-provision-appdb).
Supply `SQL_CONNECTION_STRING` in the installed driver's format, with encryption enabled and
certificate validation enabled in Azure. Never split the value on semicolons or log it: quoted
secrets can contain delimiters. Configure the pool *once per process* and size all replicas
together. Bound attempts, waits and query timeouts to the caller's deadline.

## .NET: Microsoft.Data.SqlClient and EF Core

SqlClient pools by connection string; dispose each logical connection after use. EF Core's SQL
Server execution strategy classifies transient errors. Don't add another query retry around it.

```csharp
var raw = Environment.GetEnvironmentVariable("SQL_CONNECTION_STRING")
    ?? throw new InvalidOperationException("SQL_CONNECTION_STRING not set");
var settings = new Microsoft.Data.SqlClient.SqlConnectionStringBuilder(raw)
{
    Pooling = true, MaxPoolSize = 10, ConnectTimeout = 30,
};
builder.Services.AddDbContext<AppDbContext>(options =>
    options.UseSqlServer(settings.ConnectionString, sql =>
        sql.EnableRetryOnFailure(maxRetryCount: 3, maxRetryDelay: TimeSpan.FromSeconds(30),
                                 errorNumbersToAdd: null)));
```

`ConnectRetryCount`/`ConnectRetryInterval` provide connection recovery, not arbitrary command
replay. A user transaction must be executed as a unit by the execution strategy, **and**
the app must address commit uncertainty. See the write boundary below.

## Node.js: mssql with Tedious

Requires `mssql` in the app and `SELECT` on `dbo.widgets(id, name)`. Substitute an existing
readable table; provisioning `appdb` does not create one.

Use the installed `mssql` library's connection-string parser. Keep a single in-flight connect
promise so concurrent callers share the pool; forget a *rejected* promise so the next attempt
can connect. Each read attempt acquires a new request from the pool.

```js
import sql from "mssql";

const raw = process.env.SQL_CONNECTION_STRING;
if (!raw) throw new Error("SQL_CONNECTION_STRING not set");
const config = sql.ConnectionPool.parseConnectionString(raw);
config.options = { ...config.options, maxRetriesOnTransientErrors: 3, connectionRetryInterval: 5000 };
config.pool = { max: 10, min: 0, idleTimeoutMillis: 30000 };
config.connectionTimeout = 15000;
config.requestTimeout = 15000;
let pending;

function getPool() {
  if (!pending) {
    const pool = new sql.ConnectionPool(config);
    pool.on("error", err => console.error("SQL pool error", err.code));
    pending = pool.connect().catch(err => {
      pending = undefined;
      throw err;
    });
  }
  return pending;
}

const serviceErrors = new Set([40197, 40501, 40613, 10928, 10929, 49918, 49919, 49920]);
function transient(err) {
  if (err.code === "ELOGIN") return false; // Tedious owns login retries.
  const native = err.number ?? err.originalError?.info?.number;
  return serviceErrors.has(native) || err.code === "ECONNRESET"
    || err.originalError?.cause?.code === "ECONNRESET";
}

async function getWidget(name) {
  for (let attempt = 0; ; attempt++) {
    try {
      const pool = await getPool();
      return await pool.request().input("name", sql.NVarChar, name)
        .query("SELECT id, name FROM dbo.widgets WHERE name = @name");
    } catch (err) {
      if (attempt >= 2 || !transient(err)) throw err;
      const delay = 5000 * 2 ** attempt + Math.random() * 500;
      await new Promise(resolve => setTimeout(resolve, delay));
    }
  }
}
```

At login, Tedious can see the server's `40613` and retry before `connect()` settles. Choose the
retry count and interval for the startup deadline, allowing time for each open. The final
`ELOGIN` need not retain the SQL number: propagate it, don't retry every login failure. Clearing
`pending` lets a later caller connect after resume. After draining requests at shutdown, close
the connected pool, not on every request error.

## Python: pyodbc with Microsoft ODBC Driver 18

Install `pyodbc` and `tenacity` in the app environment and register Driver 18 on that host.
Use an existing readable table in place of `dbo.widgets(id, name)` if needed.

Supply a native ODBC string (`Driver={ODBC Driver 18 for SQL Server};...;Encrypt=yes;TrustServerCertificate=no`).
`pyodbc` can use driver-manager pooling; `close()` releases the logical connection. Do not share
a cursor or connection across requests. Bound concurrent checkouts even when the driver manager
does not expose pool-size controls. This example retries only communications-link failure
(`08S01`) or a recognized SQL Server native error in an ODBC diagnostic record.

```python
import os
import re
from contextlib import closing
from threading import BoundedSemaphore

import pyodbc
from tenacity import retry, retry_if_exception, stop_after_attempt, wait_exponential_jitter

odbc = os.environ["SQL_CONNECTION_STRING"]
slots = BoundedSemaphore(10)
service_errors = {40197, 40501, 40613, 10928, 10929, 49918, 49919, 49920}

def transient(exc):
    if not isinstance(exc, pyodbc.Error) or not exc.args:
        return False
    if exc.args[0] == "08S01":
        return True
    for record in exc.args[1:]:
        if isinstance(record, str) and "[SQL Server]" in record:
            match = re.search(r"\((\d+)\)(?: \(SQL\w+\))?\s*$", record)
            if match and int(match[1]) in service_errors:
                return True
    return False

@retry(retry=retry_if_exception(transient), stop=stop_after_attempt(3),
       wait=wait_exponential_jitter(initial=5, max=30), reraise=True)
def get_widget(name):
    if not slots.acquire(timeout=5):
        raise TimeoutError("SQL checkout limit reached")
    try:
        with closing(pyodbc.connect(odbc, timeout=15, autocommit=True)) as conn:
            conn.timeout = 15
            with closing(conn.cursor()) as cur:
                cur.execute("SELECT id, name FROM dbo.widgets WHERE name = ?", name)
                return cur.fetchall()
    finally:
        slots.release()
```

## Write boundary: loss of COMMIT acknowledgement

A lost connection after sending `COMMIT` does not tell you whether it committed. An atomic
transaction may have succeeded in full; blindly retrying it can duplicate **all** its effects.
Generate a stable operation ID *before* attempting the work. In the same transaction, enforce a
unique key for that ID, record the result and apply all database changes. On a fresh connection
check the ID and payload against the authoritative database. Return an existing matching result,
or retry using the **same** key under the same uniqueness guard; handle concurrent duplicates by
reading their outcome. An unprotected check-then-insert, `MERGE` alone, and retrying an EF delegate
are not deduplication. Coordinate external effects separately (for example via an outbox).
If the outcome cannot be verified or deduplicated, stop and report it as unknown.

Sources: [Azure SQL transient errors](https://learn.microsoft.com/azure/azure-sql/database/troubleshoot-common-connectivity-issues),
[EF Core commit verification](https://learn.microsoft.com/ef/core/miscellaneous/connection-resiliency#transaction-commit-failure-and-the-idempotency-issue),
[node-mssql pooling](https://github.com/tediousjs/node-mssql#connection-pools).
