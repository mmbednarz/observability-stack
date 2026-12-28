/*
  AI assistant (Grafana MCP, query_sql) - read-only access to WEBCON configuration and logs.
  Data source 'WEBCON MCP SQL' (uid webcon-mcp-sql), enabled with the installer switch -McpConfigSql.

  What the login gets (column-level SELECT, no db_datareader, no data of the applications):
    - content database:       names / ids of applications, processes, workflows, steps, paths, form types, actions,
                              business rules, automations, data sources, plugins + dictionaries (Dic*) - to translate
                              the ids from traces (webcon.rule.id, webcon.path.id, webcon.action.id ...) into names.
    - configuration database: logs - AdminWFEventLogs, AdminServiceLogs, AdminAPILogs, infrastructure.Logs
                              (TraceId / SpanId link a log entry to a trace).
  What it does NOT get: rule / action / data source bodies and settings (they can contain credentials), connections,
  message and exception texts of the logs, user names and IP addresses, identity, licences, application data.
  The log tables have no index on the date column - filter by the id column (e.g. WEL_ID > <last id>).

  A separate login (not the exporter login and not the reader of the 'WEBCON SQL' data source): any MCP client can run
  queries with it. Tables or columns that do not exist in your WEBCON version are skipped.

  Run by a DBA (sysadmin / securityadmin + db_owner in both databases). Idempotent; run it again after a WEBCON upgrade.
  The installer does it itself with -CreateSqlLogins.
*/
USE [master];
GO

DECLARE @login     sysname       = N'svc_obs_mcp_reader';                 -- <== login name
DECLARE @databases nvarchar(max) = N'WEBCON_Content,WEBCON_Config';       -- <== content database, configuration database (comma-separated)

-- CREATE LOGIN [svc_obs_mcp_reader] WITH PASSWORD = N'<strong_password>', CHECK_POLICY = ON, DEFAULT_DATABASE = [master];

IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = @login)
BEGIN
    RAISERROR(N'Login %s does not exist - create it (CREATE LOGIN above) and run the script again.', 16, 1, @login);
    RETURN;
END;

-- table:columns pairs separated by ';' ('*' = whole table, only for dictionaries)
DECLARE @spec nvarchar(max) = N''
  + N'dbo.WFApplications:APP_ID,APP_Name,APP_Description,APP_Guid;'
  + N'dbo.WFApplicationsLinkedProcesses:*;'
  + N'dbo.WFDefinitions:DEF_ID,DEF_Name,DEF_Acronym,DEF_APPID,DEF_Guid,DEF_Description,DEF_IsProductionProcess;'
  + N'dbo.WorkFlows:WF_ID,WF_WFDEFID,WF_Name,WF_Acronym,WF_Version,WF_Guid,WF_OnSaveAUTMID,WF_OnDeleteAUTMID,WF_OnAttachmentAddAUTMID,WF_OnBrowserOpeningAUTMID;'
  + N'dbo.WFSteps:STP_ID,STP_WFID,STP_Name,STP_TypeId,STP_IsFinish,STP_Order,STP_Guid,STP_OnEntryAUTMID,STP_OnExitAUTMID,STP_OnSaveAUTMID,STP_OnDeleteAUTMID,STP_OnAttachmentAddAUTMID,STP_OnBrowserOpeningAUTMID;'
  + N'dbo.WFAvaiblePaths:PATH_ID,PATH_Name,PATH_STPID,PATH_NextSTPID,PATH_Description,PATH_Guid,PATH_AUTMID;'
  + N'dbo.WFDocTypes:DTYPE_ID,DTYPE_DEFID,DTYPE_PARID,DTYPE_Name,DTYPE_Acronym;'
  + N'dbo.WFStepForms:FRM_ID,FRM_Name,FRM_STPID,FRM_WFID,FRM_FormType;'
  + N'dbo.WFActions:ACT_ID,ACT_Name,ACT_STPID,ACT_PATHID,ACT_WFID,ACT_DEFID,ACT_ActionTypeID,ACT_Order,ACT_IsActive,ACT_Description,ACT_AUTMID,ACT_RADID;'
  + N'dbo.WFBusinessRuleDefinitions:BRD_ID,BRD_DEFID,BRD_Name,BRD_GroupID,BRD_RuleType,BRD_ReturnedValueType,BRD_IsLocal;'
  + N'dbo.Automations:AUTM_ID,AUTM_Name,AUTM_DEFID,AUTM_AUTMID,AUTM_IsActive;'
  + N'dbo.WFRecurrentActionsDefinitions:RAD_ID,RAD_WFID,RAD_Name,RAD_TypeId,RAD_Interval,RAD_AUTMID,RAD_Description;'
  + N'dbo.WFDataSources:WFS_ID,WFS_Name,WFS_Type,WFS_Description,WFS_DeskType,WFS_IsSystem;'
  + N'dbo.WFPlugIns:PLU_ID,PLU_Name,PLU_AssemblyFullName;'
  + N'dbo.UdaDefinitions:UDA_ID,UDA_Name,UDA_IsActive;'
  + N'dbo.DicStepTypes:*;dbo.DicActionTypes:*;dbo.DicActionKinds:*;dbo.DicLogCategories:*;dbo.DicLogSources:*;'
  + N'dbo.DicElementStatuses:*;dbo.DicWFFieldTypes:*;dbo.DicBusinessRulesTypes:*;dbo.DicBusinessRulesReturnedValueTypes:*;'
  + N'dbo.AdminWFEventLogs:WEL_ID,WEL_DateAndTime,WEL_Level,WEL_Source,WEL_Category,WEL_Name,WEL_WFDID,WEL_DEFID,WEL_CDID,WEL_ManagedThreadID,WEL_ErrorGuid;'
  + N'dbo.AdminServiceLogs:SL_ID,SL_TSInsert,SL_ServiceID,SL_ContentDbId,SL_Title,SL_Category,SL_Status,SL_Role,SL_ManagedThreadID;'
  + N'dbo.AdminAPILogs:WSAL_ID,WSAL_TSInsert,WSAL_RequestStartTime,WSAL_MethodName,WSAL_Route,WSAL_Version,WSAL_CDID,WSAL_ErrorGuid;'
  + N'infrastructure.Logs:Id,TimeStamp,Level,MessageTemplate,TraceId,SpanId;';

-- executed in each database (sp_executesql of that database)
DECLARE @body nvarchar(max) = N'
DECLARE @t nvarchar(256), @c nvarchar(max), @cols nvarchar(max), @n nvarchar(max), @obj nvarchar(300), @cnt int = 0;
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = @login)
BEGIN
    SET @n = N''CREATE USER '' + QUOTENAME(@login) + N'' FOR LOGIN '' + QUOTENAME(@login);
    EXEC (@n);
END;
DECLARE s CURSOR LOCAL FAST_FORWARD FOR
    SELECT LEFT(value, CHARINDEX(N'':'', value) - 1), SUBSTRING(value, CHARINDEX(N'':'', value) + 1, 4000)
    FROM STRING_SPLIT(@spec, N'';'') WHERE CHARINDEX(N'':'', value) > 0;
OPEN s;
FETCH NEXT FROM s INTO @t, @c;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF OBJECT_ID(@t, N''U'') IS NOT NULL
    BEGIN
        SET @obj = QUOTENAME(PARSENAME(@t, 2)) + N''.'' + QUOTENAME(PARSENAME(@t, 1));
        IF @c = N''*''
            SET @n = N''GRANT SELECT ON '' + @obj + N'' TO '' + QUOTENAME(@login);
        ELSE
        BEGIN
            SET @cols = STUFF((SELECT N'', '' + QUOTENAME(LTRIM(RTRIM(value))) FROM STRING_SPLIT(@c, N'','')
                               WHERE COL_LENGTH(@t, LTRIM(RTRIM(value))) IS NOT NULL FOR XML PATH('''')), 1, 2, N'''');
            SET @n = CASE WHEN @cols IS NULL THEN NULL
                          ELSE N''GRANT SELECT ('' + @cols + N'') ON '' + @obj + N'' TO '' + QUOTENAME(@login) END;
        END;
        IF @n IS NOT NULL BEGIN EXEC (@n); SET @cnt += 1; END;
    END;
    FETCH NEXT FROM s INTO @t, @c;
END;
CLOSE s;
DEALLOCATE s;
RAISERROR(N''Database %s: SELECT granted on %d tables.'', 10, 1, @dbname, @cnt) WITH NOWAIT;
';

DECLARE @db sysname, @exec nvarchar(400);
DECLARE dbs CURSOR LOCAL FAST_FORWARD FOR
    SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@databases, N',') WHERE LTRIM(RTRIM(value)) <> N'';
OPEN dbs;
FETCH NEXT FROM dbs INTO @db;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF DB_ID(@db) IS NULL
        RAISERROR(N'Database %s does not exist - skipped.', 10, 1, @db) WITH NOWAIT;
    ELSE
    BEGIN
        SET @exec = QUOTENAME(@db) + N'.sys.sp_executesql';
        EXEC @exec @body, N'@login sysname, @spec nvarchar(max), @dbname sysname', @login, @spec, @db;
    END;
    FETCH NEXT FROM dbs INTO @db;
END;
CLOSE dbs;
DEALLOCATE dbs;
GO

/*
  Verification (as the login, in the content database): ids -> names (should return data), and the credentials table (a permission error):
    SELECT TOP (5) BRD_ID, BRD_Name FROM dbo.WFBusinessRuleDefinitions;
    SELECT TOP (5) WFC_ID FROM dbo.WFDataConnections;     -- must fail: SELECT permission was denied
*/
