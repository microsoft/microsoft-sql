### TestConnectivity - platform-aware connectivity troubleshooting recommendations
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
DECLARE @rec TABLE
(
    SortOrder       int IDENTITY(1,1),
    Platform        nvarchar(60),
    Severity        nvarchar(20),  -- 'Critical', 'Warning', 'Info'
    Recommendation  nvarchar(max)
);
-- Common baseline (applies to all flavors)
INSERT INTO @rec(Platform, Severity, Recommendation)
VALUES
(@Platform, N'Critical', N'Validate server/FQDN/connection string and confirm the SQL port.'),
(@Platform, N'Critical', N'From the client/network host, test TCP port reachability: PowerShell "Test-NetConnection -ComputerName <server> -Port 1433" (or custom port), and/or "sqlcmd" to validate end-to-end SQL connectivity.');
-- Azure SQL Database recommendations
IF @EngineEdition = 5
BEGIN
    INSERT INTO @rec(Platform, Severity, Recommendation)
    VALUES
    (@Platform, N'Warning', N'Connect to [master] and run ListFirewallRules to check the client IP named by the error. Propose only the required rule; add or change it only with explicit approval.'),
    (@Platform, N'Warning', N'Review "Allow Azure services" setting in Azure Portal > Networking (avoid enabling broadly in production).'),
    (@Platform, N'Info', N'Verify DNS resolves to intended endpoint (private vs public). Run Azure SQL Connectivity Checker: https://github.com/Azure/SQL-Connectivity-Checker');
END
-- Azure SQL Managed Instance recommendations
IF @EngineEdition = 8
BEGIN
    INSERT INTO @rec(Platform, Severity, Recommendation)
    VALUES
    (@Platform, N'Critical', N'Run Azure SQL Connectivity Checker: https://github.com/Azure/SQL-Connectivity-Checker'),
    (@Platform, N'Critical', N'Test-NetConnection <server>.database.windows.net -Port <TCPPort> — confirm TcpTestSucceeded=True.'),
    (@Platform, N'Critical', N'Validate VNET path, NSG rules on MI subnet (inbound 1433), and DNS resolution (custom DNS/private DNS zone misconfig is common).'),
    (@Platform, N'Warning', N'Public vs private endpoint? Public: https://learn.microsoft.com/azure/azure-sql/managed-instance/public-endpoint-configure'),
    (@Platform, N'Warning', N'Validate route tables (UDR/forced tunneling/NVA paths can break connectivity).');
END
-- Fabric SQL Database recommendations
IF @EngineEdition = 12
BEGIN
    INSERT INTO @rec(Platform, Severity, Recommendation)
    VALUES
    (@Platform, N'Critical', N'Fabric SQL Database: Verify workspace access and permissions in Microsoft Fabric portal.'),
    (@Platform, N'Warning', N'Fabric SQL Database: Use the SQL connection string from the SQL database item, including its database name. Do not substitute a lakehouse/warehouse analytics endpoint.'),
    (@Platform, N'Info', N'Fabric SQL Database: Ensure you are using Microsoft Entra authentication (SQL auth not supported).'),
    (@Platform, N'Warning', N'Fabric SQL Database: Validate network path if using private endpoints or ExpressRoute.');
END
-- SQL Server on Azure VM/on-prem recommendations (excludes Fabric)
IF @EngineEdition IN (1, 2, 3, 4)
BEGIN
    INSERT INTO @rec(Platform, Severity, Recommendation)
    VALUES
    (@Platform, N'Critical', N'Verify SQL Server is started (error log: "SQL Server is now ready for client connections").'),
    (@Platform, N'Critical', N'Validate NSG rules (NIC/subnet) allow inbound TCP to SQL port. Validate Windows Firewall (and UDP 1434 for SQL Browser/named instances).'),
    (@Platform, N'Critical', N'Checklist: https://learn.microsoft.com/troubleshoot/sql/database-engine/connect/resolve-connectivity-errors-checklist'),
    (@Platform, N'Warning', N'If using Public IP/LB, validate inbound NAT/LB rules map to correct backend port and AG listener config.');
END
-- Emit recommendations as a result set (ordered by severity priority)
SELECT
    Platform,
    Severity,
    Recommendation
FROM @rec
ORDER BY
    CASE Severity
        WHEN N'Critical' THEN 1
        WHEN N'Warning' THEN 2
        WHEN N'Info' THEN 3
        ELSE 4
    END,
    SortOrder
    OPTION (MAXDOP 1);
```
