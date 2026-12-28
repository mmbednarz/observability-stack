#Requires -Version 5.1
<#
.SYNOPSIS
    Creates the SQL logins and grants the permissions needed by the observability stack (without installing the stack).

.DESCRIPTION
    Run as a SQL Server sysadmin (Windows authentication). Creates (or resets the password of):
      - the exporter login (VIEW SERVER STATE, VIEW ANY DEFINITION; optionally column-level SELECT for the content database metrics),
      - the reader login of the Grafana 'WEBCON SQL' data source (SELECT on 5 tables of the WEBCON content database).
      - with -McpConfigSql: the login of the 'WEBCON MCP SQL' data source (configuration and logs for the AI assistant, sql\grant-webcon-mcp-reader.sql;
        -ConfigDatabase defaults to <content database>_Config).
    The permissions come from sql\*.sql - the same scripts the installer uses. Idempotent.
    With -PrintOnly nothing is executed: the T-SQL for a DBA is saved to -OutputPath (the file contains passwords - delete it after use).
    Install-ObservabilityStack.ps1 -CreateSqlLogins does the same automatically and generates the passwords.

.EXAMPLE
    .\scripts\Initialize-SqlLogins.ps1 -SqlServer 'SQLDEV01\BPS' -ContentDatabase 'WEBCON_Content' -WithDbMetrics

.EXAMPLE
    .\scripts\Initialize-SqlLogins.ps1 -SqlServer 'SQLDEV01' -ContentDatabase 'WEBCON_Content' -PrintOnly -OutputPath .\sql-for-dba.sql
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SqlServer,
    [string]$ExporterLogin = 'svc_obs_mssql_exporter',
    [Security.SecureString]$ExporterPassword,
    [string]$ReaderLogin = 'svc_obs_grafana_reader',
    [Security.SecureString]$ReaderPassword,
    [string]$ContentDatabase = 'WEBCON_Content',
    [switch]$McpConfigSql,
    [string]$McpLogin = 'svc_obs_mcp_reader',
    [Security.SecureString]$McpPassword,
    [string]$ConfigDatabase,
    [switch]$WithDbMetrics,
    [switch]$PrintOnly,
    [string]$OutputPath = '.\sql-for-dba.sql',
    [bool]$SqlEncrypt = $true,
    [bool]$SqlTrustServerCertificate = $true
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'modules\ObservabilityStack.psm1') -Force -DisableNameChecking

if ($ContentDatabase -notmatch '^[^\[\]''";]+$') { throw "-ContentDatabase: invalid characters in database name '$ContentDatabase'." }
if ($ExporterLogin -and -not $ExporterPassword) { $ExporterPassword = Read-Host "Password for $ExporterLogin" -AsSecureString }
if ($ReaderLogin -and -not $ReaderPassword) { $ReaderPassword = Read-Host "Password for $ReaderLogin" -AsSecureString }
if ($McpConfigSql) {
    if (-not $ConfigDatabase) { $ConfigDatabase = "${ContentDatabase}_Config" }
    if (-not $McpPassword) { $McpPassword = Read-Host "Password for $McpLogin" -AsSecureString }
}
$mcpPlain = $null; if ($McpConfigSql -and $McpPassword) { $mcpPlain = ConvertFrom-SecureStringPlain $McpPassword }
$mcpLoginName = ''; if ($McpConfigSql) { $mcpLoginName = $McpLogin }
$exporterPlain = $null; if ($ExporterPassword) { $exporterPlain = ConvertFrom-SecureStringPlain $ExporterPassword }
$readerPlain = $null; if ($ReaderPassword) { $readerPlain = ConvertFrom-SecureStringPlain $ReaderPassword }
$sqlRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'sql'

if ($PrintOnly) {
    Write-Step 'Script for a DBA'
    $sql = Get-ObservabilitySqlScript -SqlScriptRoot $sqlRoot -ExporterLogin $ExporterLogin -ExporterPassword $exporterPlain `
        -ReaderLogin $ReaderLogin -ReaderPassword $readerPlain -ContentDatabase $ContentDatabase -WithDbMetrics:$WithDbMetrics `
        -McpLogin $mcpLoginName -McpPassword $mcpPlain -ConfigDatabase $ConfigDatabase
    [IO.File]::WriteAllText($OutputPath, $sql, (New-Object System.Text.UTF8Encoding($true)))
    Write-Ok "Saved $OutputPath (contains passwords - delete it after running)."
    exit 0
}

$adminCs = "Data Source=$SqlServer;Initial Catalog=master;Integrated Security=True;Application Name=webcon-observability-installer;Encrypt=$SqlEncrypt;TrustServerCertificate=$SqlTrustServerCertificate;Connect Timeout=15"
Write-Step "SQL Server $SqlServer - logins and permissions"
if (-not (Test-SqlSysadmin -ConnectionString $adminCs)) {
    throw "Account $env:USERDOMAIN\$env:USERNAME is not a sysadmin on $SqlServer (or cannot connect). Run as a DBA, or use -PrintOnly and give the file to a DBA."
}
$r = Initialize-ObservabilitySqlLogins -AdminConnectionString $adminCs -SqlScriptRoot $sqlRoot `
    -ExporterLogin $ExporterLogin -ExporterPassword $exporterPlain -ReaderLogin $ReaderLogin -ReaderPassword $readerPlain `
    -ContentDatabase $ContentDatabase -WithDbMetrics:$WithDbMetrics -McpLogin $mcpLoginName -McpPassword $mcpPlain -ConfigDatabase $ConfigDatabase
if ((-not $ExporterLogin -or $r.ExporterOk) -and (-not $ReaderLogin -or $r.ReaderOk) -and (-not $mcpLoginName -or $r.McpOk)) { Write-Ok 'Done. Verification: scripts\Test-SqlExporterLogin.ps1.' }
else { Write-Warn 'Done with warnings (see above).' }
