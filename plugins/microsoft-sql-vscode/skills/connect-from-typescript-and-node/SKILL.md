---
name: connect-from-typescript-and-node
description: "Use when connecting Node.js or TypeScript to Azure SQL Database with mssql: passwordless Entra authentication, shared pools, failed pool initialization, or typed parameterized queries. For Prisma use prisma-azure-sql."
---

# Connect from TypeScript and Node.js

Use the `mssql` npm package (node-mssql) for pooling and requests. Its default driver, `tedious`, implements the TDS wire protocol. Microsoft contributes to Tedious, but it is community-supported and does not come with Microsoft support. This example uses Tedious, not the optional native driver. It needs a Node runtime with TCP access to the Azure SQL endpoint.

## Configure one pool per database and identity per process

Run `npm install mssql`; for TypeScript also run `npm install -D @types/mssql`. Pin a supported Node version and lock dependencies; check the engine requirements of both `mssql` and `tedious` when upgrading. Copy [db.mts](references/db.mts) beside the lookup below (`db.mjs` is its compiled ESM filename). Supply `AZURE_SQL_SERVER` (the server FQDN) and `AZURE_SQL_DATABASE` from trusted deployment configuration, never from request data.

The module uses `azure-active-directory-default`: sign in locally with a developer identity (for example, `az login`), or enable managed identity on the Azure host. Set `AZURE_CLIENT_ID` for a user-assigned managed identity. Have an administrator create a user for the intended identity in the **target database** and grant only the permissions the app needs, such as `SELECT` on `dbo.Person`. Keep `encrypt: true` and `trustServerCertificate: false`; fix hostname or certificate failures rather than bypassing validation.

`sql.connect()` uses a global pool; `sql.close()` in a route tears it down for other requests, causing closed-connection errors and repeated TLS/login handshakes. Raising the timeout or pool maximum won't fix that. Instead, the module exports `getPool()`: it caches the **pending promise**, not just the connected pool. Concurrent callers share the first attempt, including its error; rejection clears the cache so a later call can connect. This is not a query retry. Warm serverless invocations can reuse the pool, but other processes have their own; size `pool.max` across all replicas.

## Query, verify, shut down

Use a fresh request on the shared pool. Validate external input (here, an integer in the SQL `int` range) and bind values separately from SQL:

```ts
import sql from 'mssql';
import { getPool } from './db.mjs';

export async function findPerson(id: number) {
  if (!Number.isInteger(id) || id < -2147483648 || id > 2147483647)
    throw new RangeError('Expected a SQL int');
  const pool = await getPool();
  const result = await pool.request().input('id', sql.Int, id)
    .query<{ id: number; first_name: string }>(
      'SELECT id, first_name FROM dbo.Person WHERE id = @id');
  return result.recordset;
}
```

`query<T>()` describes the expected rows; it does not validate them at runtime. Through **the app's pool**, run `SELECT DB_NAME() AS db, USER_NAME() AS db_user` and compare both values with the deployment's expected database and principal. This requires no monitoring role and verifies identity, not transport encryption. Don't elevate the app for this check.

At shutdown, stop accepting requests, drain in-flight work, then `await closePool()`. Never close in a handler. For transient-fault policy use `connect-to-azure-sql`; for principal provisioning use `entra-id-auth`. Consult [sources and diagnostics](references/sources.md) for support boundaries or TLS evidence.
