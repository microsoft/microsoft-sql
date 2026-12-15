### LoginDiagnostics - Check login status and permissions

## Contents

- Current identity and platform-specific login or database user status
- Database roles and effective permissions
- Potentially missing instance-login mappings

```sql
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

-- Parameters (set these before running)
DECLARE @LoginName nvarchar(256) = NULL;       -- NULL = current login, or specify login to check
DECLARE @ShowAllLogins bit = 0;                 -- 0 = specified login only, 1 = all logins
DECLARE @MaxResults int = 20;                   -- Max rows to return per section

DECLARE @EngineEdition int = CONVERT(int, SERVERPROPERTY('EngineEdition'));
DECLARE @TargetLogin nvarchar(256) = ISNULL(@LoginName, SUSER_SNAME());
DECLARE @CurrentUser nvarchar(256) = USER_NAME();

-- Section 1: Current Identity
SELECT
    N'1. Current Identity' AS Section,
    SUSER_SNAME() AS CurrentServerLogin,
    @CurrentUser AS CurrentDatabaseUser,
    ORIGINAL_LOGIN() AS OriginalLogin,
    CONNECTIONPROPERTY('auth_scheme') AS AuthMethod,
    IS_SRVROLEMEMBER('sysadmin') AS IsSysAdmin,
    IS_MEMBER('db_owner') AS IsDbOwner,
    @TargetLogin AS TargetLoginBeingDiagnosed;

-- Section 2: Login Status (SQL Server / MI only - not available in Azure SQL DB)
IF @EngineEdition IN (1, 2, 3, 4, 8)
BEGIN
    SELECT TOP (@MaxResults)
        N'2. Login Status' AS Section,
        sp.name AS LoginName,
        sp.type_desc AS LoginType,
        CASE sp.is_disabled WHEN 1 THEN 'DISABLED' ELSE 'Enabled' END AS LoginStatus,
        CASE CONVERT(int, LOGINPROPERTY(sp.name, 'IsLocked'))
            WHEN 1 THEN 'LOCKED' WHEN 0 THEN 'Not Locked' ELSE 'Not available' END AS LockStatus,
        sl.is_expiration_checked AS PasswordExpirationChecked,
        sp.default_database_name AS DefaultDatabase,
        sp.create_date AS CreatedDate,
        sp.modify_date AS ModifiedDate
    FROM sys.server_principals sp
    LEFT JOIN sys.sql_logins sl ON sp.principal_id = sl.principal_id
    WHERE sp.type IN ('S', 'U', 'G', 'E', 'X')
      AND (@ShowAllLogins = 1 OR sp.name = @TargetLogin)
    ORDER BY sp.is_disabled DESC, sp.name
    OPTION (MAXDOP 1);
END

-- Section 2b: Database-scoped users on Azure SQL DB / Fabric SQL Database
IF @EngineEdition IN (5, 12)
BEGIN
    SELECT TOP (@MaxResults)
        N'2. Database Users (database-scoped target)' AS Section,
        dp.name AS UserName,
        dp.type_desc AS UserType,
        dp.authentication_type_desc AS AuthType,
        dp.create_date AS CreatedDate,
        dp.modify_date AS ModifiedDate
    FROM sys.database_principals dp
    WHERE dp.type IN ('S', 'E', 'X')  -- SQL user, External user, External group
      AND (@ShowAllLogins = 1 OR dp.name = @CurrentUser)
    ORDER BY dp.name
    OPTION (MAXDOP 1);
END

-- Section 3: Database User Permissions (with SQL Server 2016 compatibility fallback)
DECLARE @SqlVersion int = CONVERT(int, SERVERPROPERTY('ProductMajorVersion'));

IF @SqlVersion >= 14 -- SQL Server 2017+ has STRING_AGG
BEGIN
    EXEC sp_executesql N'
    SELECT
        N''3. Database Roles'' AS Section,
        dp.name AS UserName,
        dp.type_desc AS UserType,
        STRING_AGG(r.name, '', '') AS DatabaseRoles
    FROM sys.database_principals dp
    LEFT JOIN sys.database_role_members drm ON dp.principal_id = drm.member_principal_id
    LEFT JOIN sys.database_principals r ON drm.role_principal_id = r.principal_id
    WHERE dp.name = @User
    GROUP BY dp.name, dp.type_desc
    OPTION (MAXDOP 1);',
    N'@User nvarchar(256)', @CurrentUser;
END
ELSE
BEGIN
    -- SQL Server 2016 compatible version using FOR XML PATH
    SELECT
        N'3. Database Roles' AS Section,
        dp.name AS UserName,
        dp.type_desc AS UserType,
        STUFF((
            SELECT ', ' + r.name
            FROM sys.database_role_members drm
            JOIN sys.database_principals r ON drm.role_principal_id = r.principal_id
            WHERE drm.member_principal_id = dp.principal_id
            FOR XML PATH(''), TYPE
        ).value('.', 'nvarchar(max)'), 1, 2, '') AS DatabaseRoles
    FROM sys.database_principals dp
    WHERE dp.name = @CurrentUser
    OPTION (MAXDOP 1);
END

-- Section 4: Effective Permissions on Current Database
-- fn_my_permissions returns: entity_name, subentity_name, permission_name
SELECT TOP (@MaxResults)
    N'4. Database Permissions' AS Section,
    entity_name AS EntityName,
    subentity_name AS SubEntityName,
    permission_name AS PermissionName
FROM fn_my_permissions(NULL, 'DATABASE')
ORDER BY permission_name
OPTION (MAXDOP 1);

-- Section 5: Potential missing instance-login mappings. Other authentication
-- mechanisms and incomplete metadata visibility must not be called orphaned.
IF @EngineEdition IN (1, 2, 3, 4, 8)  -- Server-login checks only on SQL Server / MI
BEGIN
    SELECT TOP (@MaxResults)
        N'5. Potential Orphaned Users' AS Section,
        dp.name AS UserName,
        dp.type_desc AS UserType,
        dp.sid AS UserSID,
        N'No matching server login is visible. Confirm catalog visibility and intended instance authentication before proposing an approved repair; do not drop or remap a user from this observation alone.' AS Resolution
    FROM sys.database_principals dp
    WHERE dp.type = 'S'
      AND dp.authentication_type = 1  -- INSTANCE; excludes contained, WITHOUT LOGIN, Windows and external users
      AND dp.sid IS NOT NULL
      AND dp.sid <> 0x00
      AND dp.name NOT IN ('dbo', 'guest', 'INFORMATION_SCHEMA', 'sys')
      AND NOT EXISTS (
          SELECT 1 FROM sys.server_principals sp WHERE sp.sid = dp.sid
      )
      OPTION (MAXDOP 1);
END
```
