import sql from 'mssql';

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Missing ${name}`);
  return value;
}

const config: sql.config = {
  server: required('AZURE_SQL_SERVER'),
  port: 1433,
  database: required('AZURE_SQL_DATABASE'),
  options: { encrypt: true, trustServerCertificate: false },
  authentication: {
    type: 'azure-active-directory-default',
    options: process.env.AZURE_CLIENT_ID ? { clientId: process.env.AZURE_CLIENT_ID } : {},
  },
  pool: { max: 10, min: 0, idleTimeoutMillis: 30000 },
};

let pending: Promise<sql.ConnectionPool> | undefined;

export function getPool(): Promise<sql.ConnectionPool> {
  if (!pending) {
    const pool = new sql.ConnectionPool(config);
    pool.on('error', (err: Error) => console.error('SQL pool error:', err.name));
    pending = pool.connect().catch((err: unknown) => {
      pending = undefined;
      throw err;
    });
  }
  return pending;
}

// Call only after requests have drained. A process that never connected has nothing to close.
export async function closePool(): Promise<void> {
  if (!pending) return;
  const pool = await pending;
  await pool.close();
  pending = undefined;
}
