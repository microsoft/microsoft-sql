### ListFirewallRules - Azure SQL Database server-level firewall rules

## Contents

- Azure SQL Database and `master` prerequisites
- Server firewall rules and IPv4 range matching
- Optional virtual network rule lookup

```sql
SET NOCOUNT ON;

-- Parameters (set these before running)
DECLARE @IPAddress varchar(45) = NULL;           -- NULL = auto-detect current client IP
DECLARE @IncludeVNetRules bit = 1;               -- 1 = include VNet service endpoint rules
DECLARE @MaxResults int = 50;                    -- Max firewall rules to return

DECLARE @EngineEdition int = CONVERT(int, SERVERPROPERTY('EngineEdition'));

-- Guard clause: sys.firewall_rules is only available on Azure SQL Database
IF @EngineEdition <> 5
BEGIN
    SELECT
        N'Server Firewall Rules' AS Section,
        N'OUT OF SCOPE: This query only applies to Azure SQL Database (Engine Edition 5).' AS Message,
        CASE @EngineEdition
            WHEN 8 THEN N'Azure SQL Managed Instance uses NSG rules and VNET configuration instead of firewall rules.'
            WHEN 12 THEN N'Fabric SQL Database uses database/workspace permissions and network settings in Microsoft Fabric portal.'
            WHEN 6 THEN N'Use the network controls for the Azure Synapse endpoint.'
            WHEN 11 THEN N'Use the network controls for the Synapse serverless or Fabric analytics endpoint.'
            ELSE N'Verify the endpoint type. SQL Server on-premises/VM uses host firewall and network controls.'
        END AS Guidance;
    RETURN;
END

-- Guard clause: sys.firewall_rules is only available in master database
IF DB_NAME() <> N'master'
BEGIN
    SELECT
        N'Server Firewall Rules' AS Section,
        N'ERROR: Must connect to [master] database to query sys.firewall_rules.' AS RuleName,
        N'Open a separate connection with master as the target database.' AS Resolution;
    RETURN;
END

IF OBJECT_ID(N'sys.firewall_rules', N'V') IS NULL
BEGIN
    SELECT N'Server Firewall Rules' AS Section,
           N'Server firewall rules are unavailable to this session; client IP coverage was not verified.' AS Guidance;
    RETURN;
END

-- Use provided IP or auto-detect from current connection
DECLARE @ClientIP varchar(45) = ISNULL(@IPAddress, CONVERT(varchar(45), CONNECTIONPROPERTY('client_net_address')));
DECLARE @ClientIPInt bigint = NULL;

-- Convert client IP to bigint for range comparison (IPv4 only)
IF @ClientIP IS NOT NULL
   AND @ClientIP NOT LIKE '<%'
   AND CHARINDEX(':', @ClientIP) = 0
BEGIN
    SET @ClientIPInt =
        (TRY_CONVERT(bigint, PARSENAME(@ClientIP, 4)) * 256 * 256 * 256) +
        (TRY_CONVERT(bigint, PARSENAME(@ClientIP, 3)) * 256 * 256) +
        (TRY_CONVERT(bigint, PARSENAME(@ClientIP, 2)) * 256) +
        (TRY_CONVERT(bigint, PARSENAME(@ClientIP, 1)));
END

-- Show current client IP first
SELECT
    N'Current Client IP' AS Section,
    @ClientIP AS ClientIP,
    CASE WHEN @IPAddress IS NULL THEN N'(auto-detected)' ELSE N'(user specified)' END AS Source;

-- List all firewall rules with client IP match indicator
SELECT TOP (@MaxResults)
    N'Server Firewall Rules' AS Section,
    name AS RuleName,
    start_ip_address AS StartIP,
    end_ip_address AS EndIP,
    CASE
        WHEN start_ip_address = '0.0.0.0' AND end_ip_address = '0.0.0.0'
        THEN 'Allow Azure Services (Security Risk!)'
        WHEN start_ip_address = end_ip_address
        THEN 'Single IP'
        ELSE 'IP Range'
    END AS RuleType,
    CASE
        WHEN @ClientIPInt IS NULL THEN 'Unable to check'
        WHEN @ClientIPInt BETWEEN
            (TRY_CONVERT(bigint, PARSENAME(start_ip_address, 4)) * 256 * 256 * 256) +
            (TRY_CONVERT(bigint, PARSENAME(start_ip_address, 3)) * 256 * 256) +
            (TRY_CONVERT(bigint, PARSENAME(start_ip_address, 2)) * 256) +
            (TRY_CONVERT(bigint, PARSENAME(start_ip_address, 1)))
        AND
            (TRY_CONVERT(bigint, PARSENAME(end_ip_address, 4)) * 256 * 256 * 256) +
            (TRY_CONVERT(bigint, PARSENAME(end_ip_address, 3)) * 256 * 256) +
            (TRY_CONVERT(bigint, PARSENAME(end_ip_address, 2)) * 256) +
            (TRY_CONVERT(bigint, PARSENAME(end_ip_address, 1)))
        THEN 'YES - Covers Current Client'
        ELSE 'No'
    END AS CoversCurrentClient
FROM sys.firewall_rules
ORDER BY
    CASE WHEN start_ip_address = '0.0.0.0' AND end_ip_address = '0.0.0.0' THEN 0 ELSE 1 END,
    name
    OPTION (MAXDOP 1);

-- List Virtual Network Service Endpoint rules (if enabled and available)
IF @IncludeVNetRules = 1 AND OBJECT_ID('sys.virtual_network_rules', 'V') IS NOT NULL
BEGIN
    EXEC sp_executesql N'
    SELECT
        N''Virtual Network Rules'' AS Section,
        name AS RuleName,
        virtual_network_subnet_id AS SubnetResourceId,
        CASE
            WHEN virtual_network_subnet_id LIKE ''%/subnets/%''
            THEN REVERSE(LEFT(REVERSE(virtual_network_subnet_id), CHARINDEX(''/'', REVERSE(virtual_network_subnet_id)) - 1))
            ELSE ''Unknown''
        END AS SubnetName,
        CASE state
            WHEN 0 THEN ''Initializing''
            WHEN 1 THEN ''InProgress''
            WHEN 2 THEN ''Ready''
            WHEN 3 THEN ''Deleting''
            WHEN 4 THEN ''Unknown''
            ELSE ''State: '' + CAST(state AS varchar(10))
        END AS RuleState,
        state_desc AS StateDescription
    FROM sys.virtual_network_rules
    ORDER BY name
    OPTION (MAXDOP 1);';
END
ELSE
BEGIN
    SELECT
        N'Virtual Network Rules' AS Section,
        CASE WHEN @IncludeVNetRules = 1 THEN N'Rule view unavailable to this session; VNet rules not verified.'
             ELSE N'VNet rule lookup not requested.' END AS Message;
END
```
