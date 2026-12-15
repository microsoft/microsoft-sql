### CommonConnectivityErrors - Error code reference with state details

## Contents

- Optional login failure lookup by 18456 state
- Error descriptions and recommendations filtered by native code or category

```sql
SET NOCOUNT ON;

-- Parameters (set these before running)
DECLARE @ErrorCode int = NULL;                   -- Specific error code to filter (NULL = all)
DECLARE @ErrorState int = NULL;                  -- For 18456 errors, specific state to highlight
DECLARE @Category nvarchar(50) = NULL;           -- Filter by category: 'Network', 'TLS/Certificate', 'Authentication', 'Azure Transient', 'Resource'
DECLARE @MaxResults int = 50;                    -- Max results to return

-- Error 18456 State Reference (separate section when @ErrorState is specified)
IF @ErrorState IS NOT NULL
BEGIN
    SELECT
        N'Error 18456 State Reference' AS Section,
        v.State,
        v.Meaning,
        v.Resolution
    FROM (VALUES
        (5,  N'Invalid user ID', N'Login does not exist. Verify login name spelling and case sensitivity.'),
        (7,  N'Login disabled', N'Login exists but is disabled. Run: ALTER LOGIN [name] ENABLE;'),
        (8,  N'Incorrect password', N'Password is wrong. Reset password or verify credentials.'),
        (9,  N'Password is not valid', N'The supplied password is invalid. Reset password or verify credentials.'),
        (11, N'Login valid but no server access', N'Login exists but lacks CONNECT SQL permission. Grant server access.'),
        (12, N'Login valid but no server access (trigger)', N'Same as 11, caused by login trigger.'),
        (18, N'Password must be changed', N'Password must be changed before login. User must change via SSMS or reset.'),
        (27, N'Initial database not found', N'Default database does not exist or is offline.'),
        (38, N'Requested database not found', N'Could not find the database requested by the user. Verify database name, existence, and that it is online.'),
        (46, N'Requested database not found', N'Could not find the database requested by the user (same as state 38). Verify database name, existence, and that it is online.'),
        (102, N'AAD authentication failed', N'Azure Active Directory authentication error (states 102-111). Check AAD configuration and user sync.'),
        (132, N'AAD authentication failed', N'Azure Active Directory authentication error (states 132-133). Check AAD configuration and user sync.')
    ) AS v(State, Meaning, Resolution)
    WHERE v.State = @ErrorState OR @ErrorState IS NULL
    OPTION (MAXDOP 1);
END

-- Common connectivity error codes with category for filtering
SELECT TOP (@MaxResults)
    v.ErrorCode,
    v.Category,
    v.[Description],
    v.[Resolution]
FROM (VALUES
    -- Authentication Errors
    (18456,  N'Authentication', N'Login failed',
             N'Check error STATE in SQL error log: State 5=Invalid user, State 7=Login disabled, State 8=Wrong password, State 9=Password not valid, State 11/12=Login valid but no server access, State 18=Password must be changed, State 38/46=Requested database not found, States 102-111/132-133=AAD auth failed. Run LoginDiagnostics query to check login status.'),
    (4060,   N'Authentication', N'Cannot open database requested by the login',
             N'Database may not exist, user lacks access, default database is invalid, or database is offline/restoring. Verify DB name, permissions, and DB state.'),

    -- Network Errors
    (53,     N'Network', N'Network path not found',
             N'DNS/name resolution or blocked path. Validate server FQDN and network reachability.'),
    (233,    N'Network', N'Connection broken',
             N'Forcibly closed. Check network stability, idle timeout, connection pooling.'),
    (10054,  N'Network', N'Connection reset by peer',
             N'Firewall timeout, proxy termination, or server-side kill. Check keep-alive settings.'),
    (10060,  N'Network', N'Connection timeout',
             N'Validate firewall/NSG/proxy/VPN path and DNS resolution.'),
    (10061,  N'Network', N'Connection refused',
             N'Service not started or endpoint unreachable. Verify target availability.'),

    -- Azure Transient Errors
    (40197,  N'Azure Transient', N'Service error processing request',
             N'Transient failover/scaling. Retry with backoff.'),
    (40532,  N'Authentication', N'Cannot open server requested by the login',
             N'Verify server FQDN, login target and DNS resolution using the full message. Do not infer a firewall rejection or transient condition from this number alone.'),
    (40613,  N'Azure Transient', N'Database unavailable',
             N'Resuming/scaling/failing over. Retry with exponential backoff (max 5 retries, 5-30s).'),
    (40615,  N'Network', N'Client IP address is not allowed to access the server',
             N'Check the IP address in the full error against Azure SQL firewall rules and intended routing. Propose a narrowly scoped correction; do not change rules without explicit approval.'),
    (40143,  N'Azure Transient', N'Service error processing the request',
             N'Retain the full message and any outer 40197 error. Retry transient connection failures with bounded backoff; investigate persistent failures.'),

    -- Resource Limit Errors
    (10928,  N'Resource', N'Database resource limit reached',
             N'Read the resource ID and limit type in the message: ID 1 is workers, ID 2 is sessions. Investigate concurrency and resource retention before recommending scaling.'),
    (10929,  N'Resource', N'Database resource throttling',
             N'Read the resource ID/type, usage and limit in the message. Use bounded backoff for transient throttling; investigate sustained load before recommending capacity changes.'),
    (40544,  N'Resource', N'Database quota exceeded',
             N'Delete data, archive, or scale up storage.'),
    (40549,  N'Resource', N'Long-running transaction killed',
             N'Optimize query or break into smaller batches.'),
    (49918,  N'Resource', N'Insufficient resources',
             N'Scale up DTU/vCores. Check sys.dm_db_resource_stats.'),

    -- TLS/Certificate Errors
    (-2146893019, N'TLS/Certificate', N'Untrusted certificate chain (SEC_E_UNTRUSTED_ROOT, 0x80090325)',
             N'Verify the server certificate chain and the client trust store. Configure the appropriate trusted CA and intermediates; preserve certificate validation.'),
    (-2146893007, N'TLS/Certificate', N'No common TLS/security algorithm (SEC_E_ALGORITHM_MISMATCH, 0x80090331)',
             N'Inspect supported TLS protocols, cipher suites, driver and OS policy on both ends. Update compatible components; disabling certificate verification does not fix an algorithm mismatch.'),
    (-2146893022, N'TLS/Certificate', N'Target principal name incorrect',
             N'FQDN vs certificate CN/SAN mismatch. Common with private endpoints + custom DNS.'),
    (772,    N'TLS/Certificate', N'Certificate chain untrusted',
             N'Check Windows certificate store for missing intermediate CAs.'),
    (64,     N'Network', N'The specified network name is no longer available',
             N'Inspect the provider message and failure stage. A dropped connection alone does not establish a TLS version or cipher mismatch.'),
    (20,     N'TLS/Certificate', N'Certificate not validated',
             N'Check TLS settings, cert validity, and network proxies intercepting TLS.')
) AS v(ErrorCode, Category, [Description], [Resolution])
WHERE (@ErrorCode IS NULL OR v.ErrorCode = @ErrorCode)
  AND (@Category IS NULL OR v.Category = @Category)
ORDER BY v.Category, v.ErrorCode
OPTION (MAXDOP 1);
```
