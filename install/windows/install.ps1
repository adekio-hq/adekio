#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Installs, upgrades or removes Adekio CMDB, or a remote collector, as a Windows service.

.DESCRIPTION
    The server runs under the virtual account "NT SERVICE\Adekio" (no password, least
    privilege), starts in delayed-automatic mode (a local SQL Server starts first) and is
    restarted automatically on failure. Re-running the script upgrades the binary and keeps
    the existing configuration, wherever the service reads it (-Port and -DatabaseUrl, when given,
    replace its values); it refuses an older version than the installed one unless
    -AllowDowngrade is given. Compatible with Windows PowerShell 5.1.

    The installation program (Adekio-Setup-<version>.exe) runs this script with -Progress: it then
    also prints lines "##adekio:<kind>:<value>" (steps, address, errors) that it reads.

    With -Collector, a remote collector is installed instead: service "AdekioCollector" under
    "NT SERVICE\AdekioCollector", its own folders, no inbound port. Its server address and token
    come from Settings > Collectors on the server; given again, they replace the old ones.

.EXAMPLE
    .\install.ps1 -DatabaseUrl "sqlserver://adekio:secret@sql01:1433?database=adekio"

.EXAMPLE
    $env:ADEKIO_DATABASE_URL = Read-Host 'Database URL'; .\install.ps1
    The secret stays out of the PowerShell history (also ADEKIO_COLLECTOR_TOKEN for -Token).

.EXAMPLE
    $env:ADEKIO_NOTIFICATIONS_SMTP_HOST = 'smtp.example.org'; $env:ADEKIO_NOTIFICATIONS_SMTP_FROM = 'adekio@example.org'
    $env:ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL = 'it@example.org'; .\install.ps1
    A new configuration also takes the mail server (ADEKIO_NOTIFICATIONS_SMTP_PORT, _SECURITY,
    _USERNAME, _PASSWORD, ADEKIO_NOTIFICATIONS_LANGUAGE) and the address of the admin account: the
    server copies the mail server to Settings > Notifications at its first start.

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
    [switch]$Purge,
    [switch]$AllowDowngrade,
    [switch]$Progress
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Progress lines for the installation program: ##adekio:<kind>:<value>, on one line.
function Write-Marker {
    param([Parameter(Mandatory)][string]$Kind, [string]$Value = '')
    if ($Progress) {
        Write-Host ('##adekio:{0}:{1}' -f $Kind, ($Value -replace '[\r\n]+', ' '))
    }
}

# Any terminating error is also reported to the installation program, then ends the script.
trap {
    Write-Marker -Kind 'error' -Value $_.Exception.Message
    break
}

# An option that would be ignored is refused: -Purge alone would update instead of removing.
if ($Purge -and -not $Uninstall) { throw '-Purge goes with -Uninstall.' }
if ($Collector) {
    if ($PSBoundParameters.ContainsKey('Port') -or $DatabaseUrl) { throw '-Port and -DatabaseUrl are for the server, not for a collector.' }
} elseif ($ServerUrl -or $Token -or $CaFile -or $AllowHttp) {
    throw '-ServerUrl, -Token, -CaFile and -AllowHttp go with -Collector.'
}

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

# The configuration of an installed service is the one it reads: the data directory may have been
# moved since (data_dir), or chosen at the first installation and not given again. Looking for it
# in the data directory would create a second one, without a database.
$installed = Get-CimInstance -ClassName Win32_Service -Filter "Name='$ServiceName'" -ErrorAction SilentlyContinue
if ($installed -and $installed.PathName -match '--config\s+"?([^"]+?)"?\s*$' -and (Test-Path -LiteralPath $Matches[1] -PathType Leaf)) {
    $ConfigPath = $Matches[1]
    if (-not $Uninstall) {
        $match = Select-String -LiteralPath $ConfigPath -Pattern '^data_dir:\s*["'']?([^"''#]+?)["'']?\s*(#.*)?$' | Select-Object -First 1
        if ($match) {
            $configured = $match.Matches[0].Groups[1].Value -replace '/', '\'
            if ([IO.Path]::IsPathRooted($configured)) { $DataDir = $configured }
        } else {
            $DataDir = Split-Path -Parent $ConfigPath
        }
        $LogPath = Join-Path $DataDir "logs\$LogName"
        $match = Select-String -LiteralPath $ConfigPath -Pattern '^\s+file:\s*["'']?([^"''#]+?)["'']?\s*(#.*)?$' | Select-Object -First 1
        if ($match) {
            $configured = $match.Matches[0].Groups[1].Value -replace '/', '\'
            if ([IO.Path]::IsPathRooted($configured)) { $LogPath = $configured }
        }
    }
}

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

# Version printed by an adekio program ("adekio 1.9.1 (commit ...)"), empty if unknown.
function Get-AdekioVersion {
    param([Parameter(Mandatory)][string]$Path)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Path version 2>$null
    } catch {
        return ''
    } finally {
        $ErrorActionPreference = $previous
    }
    if ($LASTEXITCODE -ne 0 -or -not $out) { return '' }
    $fields = "$out" -split '\s+'
    if ($fields.Count -ge 2 -and $fields[0] -eq 'adekio') { return $fields[1] }
    return ''
}

# Orders two release versions (1.9.1, 1.9.1-rc.2) as semantic versions: -1, 0 or 1. A version
# that does not parse (development build) compares equal: never a downgrade.
function Compare-AdekioVersion {
    param([string]$A, [string]$B)
    $re = '^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.]+))?$'
    $ma = [regex]::Match($A, $re)
    $mb = [regex]::Match($B, $re)
    if (-not $ma.Success -or -not $mb.Success) { return 0 }
    for ($i = 1; $i -le 3; $i++) {
        $x = [int64]$ma.Groups[$i].Value
        $y = [int64]$mb.Groups[$i].Value
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    $pa = $ma.Groups[4].Value
    $pb = $mb.Groups[4].Value
    if ($pa -eq $pb) { return 0 }
    if (-not $pa) { return 1 }
    if (-not $pb) { return -1 }
    $ia = $pa.Split('.')
    $ib = $pb.Split('.')
    for ($i = 0; $i -lt [Math]::Min($ia.Count, $ib.Count); $i++) {
        $na = 0L
        $nb = 0L
        $da = [int64]::TryParse($ia[$i], [ref]$na)
        $db = [int64]::TryParse($ib[$i], [ref]$nb)
        if ($da -and $db) {
            if ($na -lt $nb) { return -1 }
            if ($na -gt $nb) { return 1 }
        } elseif ($da) {
            return -1
        } elseif ($db) {
            return 1
        } else {
            $c = [string]::CompareOrdinal($ia[$i], $ib[$i])
            if ($c -lt 0) { return -1 }
            if ($c -gt 0) { return 1 }
        }
    }
    if ($ia.Count -lt $ib.Count) { return -1 }
    if ($ia.Count -gt $ib.Count) { return 1 }
    return 0
}

# Written beside, then put in place: a full disk never leaves a truncated configuration.
function Write-Config {
    param([Parameter(Mandatory)][string]$Content)
    try {
        [System.IO.File]::WriteAllText("$ConfigPath.new", $Content, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath "$ConfigPath.new" -Destination $ConfigPath -Force
    } finally {
        Remove-Item -LiteralPath "$ConfigPath.new" -Force -ErrorAction SilentlyContinue
    }
}

# Value of a key of the configuration, empty when it is not set.
function Get-ConfigValue {
    param([Parameter(Mandatory)][string]$Key)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        return "$(& $ExePath config get --file $ConfigPath $Key 2>$null)"
    } finally {
        $ErrorActionPreference = $previous
    }
}

# Writes the choices given for a server into the configuration already there, so that it never
# keeps the address of another database than the one just prepared.
function Update-Config {
    $values = @()
    if ($DatabaseUrl) { $values += "database.url=$DatabaseUrl" }
    if ($PortGiven) {
        $address = Get-ConfigValue 'server.address'
        $listen = ''
        if ($address -match '^(.*):[^:]*$') { $listen = $Matches[1] }
        $values += "server.address=${listen}:$Port"
    }
    if ($env:ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL) { $values += "security.initial_admin_email=$env:ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL" }
    if ($env:ADEKIO_NOTIFICATIONS_SMTP_HOST) {
        $smtp = @{ host = $env:ADEKIO_NOTIFICATIONS_SMTP_HOST; security = $env:ADEKIO_NOTIFICATIONS_SMTP_SECURITY
            username = $env:ADEKIO_NOTIFICATIONS_SMTP_USERNAME; password = $env:ADEKIO_NOTIFICATIONS_SMTP_PASSWORD; from = $env:ADEKIO_NOTIFICATIONS_SMTP_FROM }
        if (-not $smtp.security) { $smtp.security = 'starttls' }
        foreach ($key in $smtp.Keys) { $values += "notifications.smtp.$key=$($smtp[$key])" }
        if ($env:ADEKIO_NOTIFICATIONS_LANGUAGE) { $values += "notifications.language=$env:ADEKIO_NOTIFICATIONS_LANGUAGE" }
        $smtpPort = 25
        if ($env:ADEKIO_NOTIFICATIONS_SMTP_PORT) { $smtpPort = $env:ADEKIO_NOTIFICATIONS_SMTP_PORT }
        if ((Invoke-Adekio -Arguments @('config', 'set', '--file', $ConfigPath, "notifications.smtp.port=$smtpPort")) -ne 0) {
            throw "Cannot change $ConfigPath"
        }
    }
    if ($values.Count -eq 0) { return }
    # Windows PowerShell 5.1 does not escape the double quotes of an argument.
    $escaped = @($values | ForEach-Object { if ($PSVersionTable.PSVersion.Major -lt 7) { ($_ -replace '(\\*)"', '$1$1\"') } else { $_ } })
    if ((Invoke-Adekio -Arguments (@('config', 'set', '--file', $ConfigPath, '--string') + $escaped)) -ne 0) {
        throw "Cannot change $ConfigPath"
    }
    Write-Host "Changed in ${ConfigPath}: $(($values | ForEach-Object { ($_ -split '=', 2)[0] }) -join ' ')"
}

# ---- Uninstall -----------------------------------------------------------------
if ($Uninstall) {
    Write-Marker -Kind 'step' -Value 'stop'
    Stop-AdekioService
    Write-Marker -Kind 'step' -Value 'remove'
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
        Write-Marker -Kind 'step' -Value 'purge'
        if (Test-Path $DataDir) {
            Remove-Item -Path $DataDir -Recurse -Force
        }
        # The data directory may have been moved away from the configuration.
        if (Test-Path -LiteralPath $ConfigPath) {
            Remove-Item -LiteralPath $ConfigPath -Force
        }
        Write-Host "$DisplayName removed, including configuration and data."
    } else {
        Write-Host "$DisplayName removed. Kept $DataDir (use -Purge to delete configuration and data)."
    }
    Write-Marker -Kind 'done'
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

# Upgrade of the server: without -Port, the port of the existing configuration is kept (firewall
# rule and address shown at the end).
$PortGiven = $PSBoundParameters.ContainsKey('Port')
if (-not $Collector -and -not $PortGiven -and (Test-Path $ConfigPath)) {
    $match = Select-String -Path $ConfigPath -Pattern '^\s+address:\s*"?[^:"\s]*:(\d+)"?' | Select-Object -First 1
    if ($match) { $Port = [int]$match.Matches[0].Groups[1].Value }
}

# An older version than the installed one may not suit the database, already updated by the
# newer one: refused unless asked for.
$newVersion = Get-AdekioVersion -Path $BinaryPath
if (Test-Path $ExePath -PathType Leaf) {
    $installedVersion = Get-AdekioVersion -Path $ExePath
    if ($installedVersion -and $newVersion -and (Compare-AdekioVersion $newVersion $installedVersion) -lt 0) {
        if (-not $AllowDowngrade) {
            throw "Version $newVersion is older than the installed version $installedVersion (the database may no longer suit it): use -AllowDowngrade to install it anyway."
        }
        Write-Warning "Installing version $newVersion over the newer version $installedVersion (-AllowDowngrade)."
    }
}

# 1. Binary.
Write-Marker -Kind 'step' -Value 'binary'
Stop-AdekioService
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
# Rights of Program Files wherever the folder is: one made elsewhere (C:\Adekio, D:\...) lets every
# user change its files, and the update service runs this program as SYSTEM. Owned by the
# Administrators, even if a local user created it beforehand; read-only for the other users.
& icacls.exe $InstallDir /setowner '*S-1-5-32-544' /T /C /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls /setowner failed on $InstallDir" }
& icacls.exe $InstallDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls failed on $InstallDir" }
if (Get-ChildItem -LiteralPath $InstallDir -Force) {
    & icacls.exe (Join-Path $InstallDir '*') /reset /T /C /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /reset failed in $InstallDir" }
}
# Copied beside, then put in place: on a full disk the installed program stays.
try {
    Copy-Item -LiteralPath $BinaryPath -Destination "$ExePath.new" -Force
    if ((Get-Item -LiteralPath "$ExePath.new").Length -ne (Get-Item -LiteralPath $BinaryPath).Length) {
        throw "Copying the program to $InstallDir failed (disk full?): the installed program was not changed."
    }
    Move-Item -LiteralPath "$ExePath.new" -Destination $ExePath -Force
} finally {
    Remove-Item -LiteralPath "$ExePath.new" -Force -ErrorAction SilentlyContinue
}
Write-Host "Installed $ExePath"

# 2. Data directory and configuration: created once and never overwritten, except what is given
#    again (port and database of a server, connection of a collector).
Write-Marker -Kind 'step' -Value 'config'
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
    # Single-quoted YAML: only the quote is doubled.
    function Get-YamlText([string]$Value) { "'" + ($Value -replace "'", "''") + "'" }
    $extra = ''
    if ($env:ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL) {
        $extra += "security:`n  initial_admin_email: $(Get-YamlText $env:ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL)`n"
    }
    if ($env:ADEKIO_NOTIFICATIONS_SMTP_HOST) {
        $smtpPort = 25
        if ($env:ADEKIO_NOTIFICATIONS_SMTP_PORT -and -not [int]::TryParse($env:ADEKIO_NOTIFICATIONS_SMTP_PORT, [ref]$smtpPort)) {
            throw "ADEKIO_NOTIFICATIONS_SMTP_PORT is not a number"
        }
        $smtpSecurity = 'starttls'
        if ($env:ADEKIO_NOTIFICATIONS_SMTP_SECURITY) { $smtpSecurity = $env:ADEKIO_NOTIFICATIONS_SMTP_SECURITY }
        $mailLanguage = 'fr'
        if ($env:ADEKIO_NOTIFICATIONS_LANGUAGE) { $mailLanguage = $env:ADEKIO_NOTIFICATIONS_LANGUAGE }
        # The password stays here until the first start with a database, which removes it.
        $extra += "notifications:`n  language: $(Get-YamlText $mailLanguage)`n  smtp:`n" +
            "    host: $(Get-YamlText $env:ADEKIO_NOTIFICATIONS_SMTP_HOST)`n    port: $smtpPort`n" +
            "    security: $(Get-YamlText $smtpSecurity)`n    username: $(Get-YamlText $env:ADEKIO_NOTIFICATIONS_SMTP_USERNAME)`n" +
            "    password: $(Get-YamlText $env:ADEKIO_NOTIFICATIONS_SMTP_PASSWORD)`n    from: $(Get-YamlText $env:ADEKIO_NOTIFICATIONS_SMTP_FROM)`n"
    }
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
$extra
"@
    Write-Host "Created $ConfigPath"
} else {
    Write-Host "Keeping existing $ConfigPath"
    if (-not $Collector) { Update-Config }
}

# 3. Validate the configuration before touching the service.
Write-Marker -Kind 'step' -Value 'check'
Write-Host 'Checking configuration:'
$checkArgs = if ($Collector) { @('collector', '--check', '--config', $ConfigPath) } else { @('check', '--config', $ConfigPath) }
if ((Invoke-Adekio -Arguments $checkArgs) -ne 0) {
    throw "Configuration check failed: fix $ConfigPath and re-run."
}

# 4. Service. The binary path contains quotes, so it is set through .NET/CIM, not sc.exe.
Write-Marker -Kind 'step' -Value 'service'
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
Write-Marker -Kind 'step' -Value 'updater'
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
Write-Marker -Kind 'step' -Value 'permissions'
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "${ServiceAccount}:(OI)(CI)M" /Q | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "icacls failed on $DataDir"
}

# 6. Firewall (server only; a collector only makes outgoing connections): domain and private
#    networks only.
if (-not $Collector -and -not $NoFirewall) {
    Write-Marker -Kind 'step' -Value 'firewall'
    Get-NetFirewallRule -DisplayName $FirewallRule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -DisplayName $FirewallRule -Direction Inbound -Action Allow -Protocol TCP `
        -LocalPort $Port -Program $ExePath -Profile Domain, Private | Out-Null
    Write-Host "Firewall rule '$FirewallRule' opens TCP $Port (domain and private profiles)."
}

# 7. Start and wait until the server answers, or the collector reaches its server.
Write-Marker -Kind 'step' -Value 'start'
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
            Write-Marker -Kind 'done'
            return
        }
        if ((Get-AdekioService).Status -eq 'Stopped') {
            throw "Service stopped; see $LogPath"
        }
        continue
    }
    if ((Invoke-Adekio -Arguments @('healthcheck', '--config', $ConfigPath) -Quiet) -eq 0) {
        $scheme = 'http'
        if (Get-ConfigValue 'server.tls.cert_file') { $scheme = 'https' }
        $url = "${scheme}://$($env:COMPUTERNAME):$Port"
        Write-Host "Adekio is running: $url"
        Write-Marker -Kind 'url' -Value $url
        $initial = Join-Path $DataDir 'initial-admin-password.txt'
        if (Test-Path $initial) {
            Write-Host "First sign-in: user admin, temporary password in $initial"
            Write-Host '(readable by administrators only; to change at the first sign-in, then the file is deleted)'
            Write-Marker -Kind 'initial-password' -Value $initial
        }
        Write-Marker -Kind 'done'
        return
    }
    # No database yet (not installed, stopped, account refused): the service keeps trying by
    # itself (restarted on failure), so the installation is done and says so.
    if ((Test-Path $LogPath) -and @(Get-Content $LogPath | Select-Object -Skip $logStart | Where-Object { $_ -match 'database not reachable yet' }).Count -ge 4) {
        Write-Warning "Adekio is installed, but its database does not answer yet (or refuses the account): the service starts by itself once it answers. See $LogPath"
        Write-Marker -Kind 'warning' -Value 'no-database'
        Write-Marker -Kind 'done'
        return
    }
} while ((Get-Date) -lt $deadline)
if ($Collector) {
    Write-Warning "The collector runs but has not reached its server yet; see $LogPath"
    Write-Marker -Kind 'warning' -Value 'not-connected'
    Write-Marker -Kind 'done'
    return
}
throw "Service not healthy after $HealthTimeoutSeconds s; see $LogPath"
