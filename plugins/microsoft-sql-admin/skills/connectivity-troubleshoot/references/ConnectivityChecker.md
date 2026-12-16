### ConnectivityChecker - Comprehensive connection diagnostics

```sql
SET NOCOUNT ON;

DECLARE @EngineEdition int = CONVERT(int, SERVERPROPERTY('EngineEdition'));
DECLARE @Platform nvarchar(60) =
    CASE @EngineEdition
        WHEN 5 THEN N'Azure SQL Database'
        WHEN 8 THEN N'Azure SQL Managed Instance'
        WHEN 12 THEN N'Fabric SQL Database'
        WHEN 6 THEN N'Azure Synapse dedicated SQL pool'
        WHEN 11 THEN N'Synapse serverless / Fabric analytics endpoint'
        WHEN 1 THEN N'SQL Server (legacy desktop engine)'
        WHEN 2 THEN N'SQL Server (VM / on-prem)'
        WHEN 3 THEN N'SQL Server (VM / on-prem)'
        WHEN 4 THEN N'SQL Server (VM / on-prem)'
        ELSE N'Unknown engine; verify endpoint capabilities'
    END;

-- Section 1: Current Connection Details
SELECT
    N'1. Connection Details' AS Section,
    SYSUTCDATETIME() AS QueryExecutedAtUTC,
    @@SERVERNAME AS ServerName,
    DB_NAME() AS DatabaseName,
    @Platform AS Platform,
    SUSER_SNAME() AS LoginName,
    USER_NAME() AS DatabaseUser,
    ORIGINAL_LOGIN() AS OriginalLogin,
    CONNECTIONPROPERTY('net_transport') AS NetTransport,
    CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
    CONNECTIONPROPERTY('client_net_address') AS ClientIP,
    CONNECTIONPROPERTY('local_net_address') AS ServerIP,
    CONNECTIONPROPERTY('local_tcp_port') AS ServerPort;

-- Section 2: Encryption status and TDS protocol (not a negotiated TLS version)
SELECT
    N'2. Encryption Status' AS Section,
    c.encrypt_option AS EncryptionEnabled,
    c.protocol_type,
    c.protocol_version AS TDSProtocolVersion,
    s.host_name AS ClientHostName,
    s.program_name AS ClientApplication,
    s.client_interface_name AS ClientDriver,
    s.client_version AS ClientProtocolVersion,
    c.num_reads AS PacketsReceived,
    c.num_writes AS PacketsSent,
    DATEDIFF(SECOND, s.login_time, GETDATE()) AS ConnectionDurationSeconds
FROM sys.dm_exec_connections c
JOIN sys.dm_exec_sessions s ON c.session_id = s.session_id
WHERE c.session_id = @@SPID
OPTION (MAXDOP 1);

-- Section 3: TCP Listeners (SQL Server only - not available on Azure SQL DB, MI, or Fabric)
IF @EngineEdition IN (1, 2, 3, 4)
BEGIN
    SELECT
        N'3. TCP Listeners' AS Section,
        ip_address,
        port,
        state_desc,
        start_time
    FROM sys.dm_tcp_listener_states
    WHERE type_desc = N'TSQL'
      AND state_desc = N'ONLINE'
      OPTION (MAXDOP 1);
END

-- Section 4: Azure Connection Policy & Private Endpoint (Azure SQL only)
IF @EngineEdition = 5
BEGIN
    -- An address range is an observation, not proof of Private Link or public routing.
    DECLARE @ClientIPCheck varchar(45) = CONVERT(varchar(45), CONNECTIONPROPERTY('client_net_address'));
    DECLARE @IsPrivateAddress bit =
        CASE
            WHEN @ClientIPCheck LIKE '10.%' THEN 1
            WHEN @ClientIPCheck LIKE '172.1[6-9].%' OR @ClientIPCheck LIKE '172.2[0-9].%' OR @ClientIPCheck LIKE '172.3[0-1].%' THEN 1
            WHEN @ClientIPCheck LIKE '192.168.%' THEN 1
            ELSE 0
        END;

    SELECT
        N'4. Azure Connection Info' AS Section,
        @ClientIPCheck AS ClientIP,
        CASE @IsPrivateAddress
            WHEN 1 THEN 'Private-range IPv4 observed'
            ELSE 'Not classified as private IPv4; IPv6 or a proxy may be involved'
        END AS ClientAddressScope,
        N'Unverified from client address alone' AS EndpointType,
        N'Confirm the endpoint from client-side DNS resolution and the Azure private endpoint resource/connection. NAT or a gateway can affect the address reported here.' AS EndpointVerification,
        N'Check the effective connection policy and the documented outbound ports for the endpoint type. Public and Private Link redirect requirements differ.' AS PolicyNote;
END
```
