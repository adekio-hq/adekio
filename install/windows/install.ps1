#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Installs, upgrades or removes Adekio CMDB, or a remote collector, as a Windows service.

.DESCRIPTION
    The server runs under the virtual account "NT SERVICE\Adekio" (no password, least
    privilege), starts in delayed-automatic mode (a local SQL Server starts first) and is
    restarted automatically on failure. Re-running the script upgrades the binary and keeps
    the existing configuration. Compatible with Windows PowerShell 5.1.

    With -Collector, a remote collector is installed instead: service "AdekioCollector" under
    "NT SERVICE\AdekioCollector", its own folders, no inbound port. Its server address and token
    come from Settings > Collectors on the server; given again, they replace the old ones.

.EXAMPLE
    .\install.ps1 -DatabaseUrl "sqlserver://adekio:secret@sql01:1433?database=adekio"

.EXAMPLE
    $env:ADEKIO_DATABASE_URL = Read-Host 'Database URL'; .\install.ps1
    The secret stays out of the PowerShell history (also ADEKIO_COLLECTOR_TOKEN for -Token).

.EXAMPLE
    .\install.ps1 -Collector -ServerUrl "https://cmdb.example.org" -Token "adkc_..."

.EXAMPLE
    .\install.ps1 -Uninstall -Purge
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'Token',
    Justification = 'The token is written to the configuration file, readable by administrators and the service only.')]
[CmdletBinding()]
param(
    [string]$BinaryPath = '',
    [string]$InstallDir = '',
    [string]$DataDir = '',
    [ValidateRange(1, 65535)]
    [int]$Port = 8080,
    [string]$DatabaseUrl = '',
    [switch]$Collector,
    [string]$ServerUrl = '',
    [string]$Token = '',
    [string]$CaFile = '',
    [switch]$AllowHttp,
    [switch]$NoFirewall,
    [switch]$Uninstall,
    [switch]$Purge
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Secrets may come from the environment rather than the command line (kept in the history).
if (-not $DatabaseUrl -and $env:ADEKIO_DATABASE_URL) { $DatabaseUrl = $env:ADEKIO_DATABASE_URL }
if (-not $Token -and $env:ADEKIO_COLLECTOR_TOKEN) { $Token = $env:ADEKIO_COLLECTOR_TOKEN }

# The server and a collector may live on the same host: each has its own service, account and
# folders.
if ($Collector) {
    $ServiceName = 'AdekioCollector'
    $DisplayName = 'Adekio collector'
    $Folder = 'Adekio Collector'
    $LogName = 'adekio-collector.log'
} else {
    $ServiceName = 'Adekio'
    $DisplayName = 'Adekio CMDB'
    $Folder = 'Adekio'
    $LogName = 'adekio.log'
}
if (-not $InstallDir) { $InstallDir = Join-Path $env:ProgramFiles $Folder }
if (-not $DataDir) { $DataDir = Join-Path $env:ProgramData $Folder }
$ServiceAccount = "NT SERVICE\$ServiceName"
# Updater: a service of the system account that installs a version requested from the console
# (Settings > Update) and looks after this service only; it runs the same program.
$UpdaterName = "${ServiceName}Update"
$FirewallRule = 'Adekio CMDB (HTTP)'
$HealthTimeoutSeconds = 90
$ExePath = Join-Path $InstallDir 'adekio.exe'
$ConfigPath = Join-Path $DataDir 'config.yaml'
$LogPath = Join-Path $DataDir "logs\$LogName"

function Get-AdekioService {
    Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
}

function Stop-AdekioService {
    # The updater first: it runs the program that is about to be replaced.
    foreach ($name in @($UpdaterName, $ServiceName)) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($service -and $service.Status -ne 'Stopped') {
            Write-Host "Stopping service $name..."
            Stop-Service -Name $name -Force
            $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
        }
    }
}

# Runs sc.exe; arguments must not contain double quotes (Windows PowerShell 5.1 does not escape them).
function Invoke-Sc {
    param([Parameter(Mandatory)][string[]]$Arguments)
    $output = & sc.exe @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "sc.exe $($Arguments -join ' ') failed with code ${LASTEXITCODE}: $output"
    }
}

# Runs adekio.exe and returns its exit code. Native stderr must not become a terminating
# error under $ErrorActionPreference = 'Stop' (Windows PowerShell 5.1 behaviour).
function Invoke-Adekio {
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$Quiet)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($Quiet) {
            & $ExePath @Arguments *> $null
        } else {
            & $ExePath @Arguments 2>&1 | ForEach-Object { Write-Host "  $_" }
        }
    } finally {
        $ErrorActionPreference = $previous
    }
    return $LASTEXITCODE
}

function Write-Config {
    param([Parameter(Mandatory)][string]$Content)
    [System.IO.File]::WriteAllText($ConfigPath, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

# ---- Uninstall -----------------------------------------------------------------
if ($Uninstall) {
    Stop-AdekioService
    if (Get-Service -Name $UpdaterName -ErrorAction SilentlyContinue) {
        Invoke-Sc -Arguments @('delete', $UpdaterName)
        Write-Host "Service $UpdaterName removed."
    }
    if (Get-AdekioService) {
        Invoke-Sc -Arguments @('delete', $ServiceName)
        Write-Host "Service $ServiceName removed."
    }
    if (-not $Collector) {
        Get-NetFirewallRule -DisplayName $FirewallRule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    }
    if (Test-Path $InstallDir) {
        Remove-Item -Path $InstallDir -Recurse -Force
    }
    if ($Purge) {
        if (Test-Path $DataDir) {
            Remove-Item -Path $DataDir -Recurse -Force
        }
        Write-Host "$DisplayName removed, including configuration and data."
    } else {
        Write-Host "$DisplayName removed. Kept $DataDir (use -Purge to delete configuration and data)."
    }
    return
}

# ---- Install / upgrade -----------------------------------------------------------
# Binary: explicit path, next to this script, release archive root, or repository build.
if (-not $BinaryPath) {
    $candidates = @(
        (Join-Path $PSScriptRoot 'adekio.exe'),
        (Join-Path $PSScriptRoot '..\..\adekio.exe'),
        (Join-Path $PSScriptRoot '..\..\bin\adekio.exe')
    )
    $BinaryPath = $candidates | Where-Object { Test-Path $_ -PathType Leaf } | Select-Object -First 1
}
if (-not $BinaryPath -or -not (Test-Path $BinaryPath -PathType Leaf)) {
    throw 'adekio.exe not found (use -BinaryPath).'
}
$BinaryPath = (Resolve-Path $BinaryPath).Path
if ($Collector) {
    if ((-not (Test-Path $ConfigPath) -or $Token -or $ServerUrl) -and (-not $Token -or -not $ServerUrl)) {
        throw '-ServerUrl and -Token are required (Settings > Collectors on the server).'
    }
    if ($CaFile -and -not (Test-Path $CaFile -PathType Leaf)) {
        throw "CA file not found: $CaFile"
    }
}

# 1. Binary.
Stop-AdekioService
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item -Path $BinaryPath -Destination $ExePath -Force
Write-Host "Installed $ExePath"

# 2. Data directory and configuration: created once and never overwritten, except the
#    connection of a collector given again (new token).
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
# Locked before anything is written to it (database password, collector token): owned by the
# Administrators, even if a local user created it beforehand, and readable by SYSTEM and the
# Administrators only; the service account is added once the service exists (step 5).
& icacls.exe $DataDir /setowner '*S-1-5-32-544' /T /C /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls /setowner failed on $DataDir" }
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls failed on $DataDir" }
if (Get-ChildItem -LiteralPath $DataDir -Force) {
    # Existing files and folders lose their own entries and take those of the data directory.
    & icacls.exe (Join-Path $DataDir '*') /reset /T /C /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /reset failed in $DataDir" }
}
# Forward slashes: backslashes are escape characters in double-quoted YAML strings.
$dataDirYaml = $DataDir -replace '\\', '/'
if ($Collector -and $Token) {
    $caLine = ''
    if ($CaFile) {
        Copy-Item -Path $CaFile -Destination (Join-Path $DataDir 'ca.pem') -Force
        $caLine = "  ca_file: `"$dataDirYaml/ca.pem`""
    }
    if (Test-Path $ConfigPath) { Write-Host "Replacing the connection in $ConfigPath" } else { Write-Host "Created $ConfigPath" }
    $allow = if ($AllowHttp) { 'true' } else { 'false' }
    Write-Config -Content @"
# Adekio remote collector. ADEKIO_* environment variables override these values.
collector:
  server_url: "$ServerUrl"
  token: "$Token"
  allow_http: $allow
$caLine
data_dir: "$dataDirYaml"
log:
  level: info
  format: text
  file: "$dataDirYaml/logs/$LogName"
"@
} elseif (-not (Test-Path $ConfigPath)) {
    Write-Config -Content @"
# Adekio CMDB configuration. ADEKIO_* environment variables override these values.
# Reference: config.example.yaml in the release archive.
server:
  address: ":$Port"
database:
  url: "$DatabaseUrl"
data_dir: "$dataDirYaml"
log:
  level: info
  format: text
  file: "$dataDirYaml/logs/$LogName"
"@
    Write-Host "Created $ConfigPath"
} else {
    Write-Host "Keeping existing $ConfigPath"
}

# 3. Validate the configuration before touching the service.
Write-Host 'Checking configuration:'
$checkArgs = if ($Collector) { @('collector', '--check', '--config', $ConfigPath) } else { @('check', '--config', $ConfigPath) }
if ((Invoke-Adekio -Arguments $checkArgs) -ne 0) {
    throw "Configuration check failed: fix $ConfigPath and re-run."
}

# 4. Service. The binary path contains quotes, so it is set through .NET/CIM, not sc.exe.
$command = if ($Collector) { 'collector' } else { 'serve' }
$binPath = "`"$ExePath`" $command --config `"$ConfigPath`""
$description = if ($Collector) { 'Adekio remote collector: polls and discovers an isolated network for the Adekio server' } else { 'Adekio CMDB and network monitoring' }
if (-not (Get-AdekioService)) {
    New-Service -Name $ServiceName -BinaryPathName $binPath -DisplayName $DisplayName `
        -Description $description -StartupType Automatic | Out-Null
    Write-Host "Service $ServiceName created."
} else {
    $result = Get-CimInstance -ClassName Win32_Service -Filter "Name='$ServiceName'" |
        Invoke-CimMethod -MethodName Change -Arguments @{ PathName = $binPath }
    if ($result.ReturnValue -ne 0) {
        throw "Updating the service binary path failed (Win32_Service.Change code $($result.ReturnValue))."
    }
    Write-Host "Service $ServiceName updated."
}
Invoke-Sc -Arguments @('config', $ServiceName, 'obj=', $ServiceAccount, 'start=', 'delayed-auto')
Invoke-Sc -Arguments @('failure', $ServiceName, 'reset=', '86400', 'actions=', 'restart/5000/restart/15000/restart/60000')
# Also apply the recovery actions when the service stops with an error code (not only on crash).
Invoke-Sc -Arguments @('failureflag', $ServiceName, '1')

# 4b. Updater. It checks the signed release, replaces the program, restarts the service and puts
#     the previous program back if the new one does not start; it restarts itself on the new
#     program (exit code 1, then the recovery actions).
$startWait = if ($Collector) { '5m' } else { '15m' }
if ((Invoke-Adekio -Arguments @('update', 'setup', '--service', $ServiceName, '--data-dir', $DataDir, '--wait', $startWait) -Quiet) -ne 0) {
    throw 'Setting up the updater failed.'
}
$updaterBin = "`"$ExePath`" update agent"
if (-not (Get-Service -Name $UpdaterName -ErrorAction SilentlyContinue)) {
    New-Service -Name $UpdaterName -BinaryPathName $updaterBin -DisplayName "$DisplayName update" `
        -Description "Installs a version of $DisplayName requested from the console (Settings > Update)" -StartupType Automatic | Out-Null
    Write-Host "Service $UpdaterName created."
} else {
    $result = Get-CimInstance -ClassName Win32_Service -Filter "Name='$UpdaterName'" |
        Invoke-CimMethod -MethodName Change -Arguments @{ PathName = $updaterBin }
    if ($result.ReturnValue -ne 0) {
        throw "Updating the updater binary path failed (Win32_Service.Change code $($result.ReturnValue))."
    }
}
Invoke-Sc -Arguments @('config', $UpdaterName, 'obj=', 'LocalSystem', 'start=', 'auto')
Invoke-Sc -Arguments @('failure', $UpdaterName, 'reset=', '86400', 'actions=', 'restart/5000/restart/5000/restart/60000')
Invoke-Sc -Arguments @('failureflag', $UpdaterName, '1')

# 5. Permissions: only SYSTEM, Administrators and the service account can access the data
#    directory (it holds the configuration: database password, collector token).
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "${ServiceAccount}:(OI)(CI)M" /Q | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "icacls failed on $DataDir"
}

# 6. Firewall (server only; a collector only makes outgoing connections): domain and private
#    networks only.
if (-not $Collector -and -not $NoFirewall) {
    Get-NetFirewallRule -DisplayName $FirewallRule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -DisplayName $FirewallRule -Direction Inbound -Action Allow -Protocol TCP `
        -LocalPort $Port -Program $ExePath -Profile Domain, Private | Out-Null
    Write-Host "Firewall rule '$FirewallRule' opens TCP $Port (domain and private profiles)."
}

# 7. Start and wait until the server answers, or the collector reaches its server.
$logStart = 0
if (Test-Path $LogPath) { $logStart = @(Get-Content $LogPath).Count }
Start-Service -Name $ServiceName
Start-Service -Name $UpdaterName
$deadline = (Get-Date).AddSeconds($HealthTimeoutSeconds)
do {
    Start-Sleep -Seconds 2
    if ($Collector) {
        if ((Test-Path $LogPath) -and (@(Get-Content $LogPath | Select-Object -Skip $logStart) -match 'connected to the server')) {
            Write-Host 'Adekio collector is running and connected to its server.'
            return
        }
        if ((Get-AdekioService).Status -eq 'Stopped') {
            throw "Service stopped; see $LogPath"
        }
        continue
    }
    if ((Invoke-Adekio -Arguments @('healthcheck', '--config', $ConfigPath) -Quiet) -eq 0) {
        Write-Host "Adekio is running: http://$($env:COMPUTERNAME):$Port"
        $initial = Join-Path $DataDir 'initial-admin-password.txt'
        if (Test-Path $initial) {
            Write-Host "First sign-in: user admin, temporary password in $initial"
            Write-Host '(readable by administrators only; to change at the first sign-in, then the file is deleted)'
        }
        return
    }
} while ((Get-Date) -lt $deadline)
if ($Collector) {
    Write-Warning "The collector runs but has not reached its server yet; see $LogPath"
    return
}
throw "Service not healthy after $HealthTimeoutSeconds s; see $LogPath"
