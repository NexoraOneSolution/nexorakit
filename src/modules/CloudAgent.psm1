<#
.SYNOPSIS
    NexoraKit Opt-In Remote Management Agent (Disabled by Default).
.DESCRIPTION
    Allows an administrator to explicitly enroll this PC into a NexoraKit Cloud
    dashboard (`nexorakit enroll <token>`), polls over HTTPS with zero inbound
    ports, verifies command HMAC signatures, and executes ONLY allowlisted
    actions (install-preset, update-all, cleanup, repair, report).
#>

$script:AllowedCloudActions = @('install-preset', 'update-all', 'cleanup', 'repair', 'report')

function Get-CloudConfigPath {
    [CmdletBinding()]
    param([string]$CustomPath)

    if ($CustomPath) { return $CustomPath }
    $dir = Join-Path -Path $env:ProgramData -ChildPath 'NexoraKit'
    if (-not (Test-Path -LiteralPath $dir)) {
        try { New-Item -ItemType Directory -Path $dir -Force | Out-Null } catch { }
    }
    return (Join-Path -Path $dir -ChildPath 'cloud-agent.json')
}

function Get-CloudEnrollmentStatus {
    [CmdletBinding()]
    param([string]$ConfigPath)

    $file = Get-CloudConfigPath -CustomPath $ConfigPath
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        return [PSCustomObject]@{
            Enabled   = $false
            Managed   = $false
            ServerUrl = ''
            DeviceId  = ''
        }
    }

    try {
        $cfg = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        return [PSCustomObject]@{
            Enabled   = [bool]$cfg.enabled
            Managed   = [bool]$cfg.enabled
            ServerUrl = [string]$cfg.serverUrl
            DeviceId  = [string]$cfg.deviceId
        }
    } catch {
        return [PSCustomObject]@{ Enabled = $false; Managed = $false; ServerUrl = ''; DeviceId = '' }
    }
}

function Test-CloudActionAllowed {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Action)

    return ($script:AllowedCloudActions -contains $Action)
}

function Get-CommandHmacSignature {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$CommandId,
        [Parameter(Mandatory = $true)][string]$Action,
        [string]$Arg = '',
        [Parameter(Mandatory = $true)][string]$DeviceSecret
    )

    $payload = "$CommandId|$Action|$Arg"
    $hmac = New-Object System.Security.Cryptography.HMACSHA256
    $hmac.Key = [System.Text.Encoding]::UTF8.GetBytes($DeviceSecret)
    $bytes = $hmac.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($payload))
    $hmac.Dispose()
    return ([BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function Test-CloudCommandSignature {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$CommandObj,
        [Parameter(Mandatory = $true)][string]$DeviceSecret
    )

    if (-not (Test-CloudActionAllowed -Action $CommandObj.action)) {
        return $false
    }
    if (-not $CommandObj.signature) {
        return $false
    }
    $expected = Get-CommandHmacSignature -CommandId $CommandObj.id -Action $CommandObj.action -Arg ([string]$CommandObj.arg) -DeviceSecret $DeviceSecret
    return ($expected -eq $CommandObj.signature.ToLowerInvariant())
}

function Enable-CloudEnrollment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Token,
        [string]$ServerUrl = 'https://nexorakit-cloud.nexoraonesolution.com',
        [string]$ConfigPath
    )

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $body = @{
        token        = $Token.Trim()
        computerName = $env:COMPUTERNAME
        os           = [Environment]::OSVersion.VersionString
    } | ConvertTo-Json

    $resp = Invoke-RestMethod -Uri "$($ServerUrl.TrimEnd('/'))/api/agent/enroll" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec 15
    if (-not $resp.ok) {
        throw "Enrollment failed: $($resp.error)"
    }

    Add-Type -AssemblyName System.Security
    $secretBytes = [System.Text.Encoding]::UTF8.GetBytes($resp.deviceSecret)
    $protectedBytes = [System.Security.Cryptography.ProtectedData]::Protect($secretBytes, $null, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)

    $cfg = [PSCustomObject]@{
        enabled               = $true
        serverUrl             = $ServerUrl.TrimEnd('/')
        deviceId              = $resp.deviceId
        deviceSecretProtected = [Convert]::ToBase64String($protectedBytes)
        enrolledAt            = (Get-Date).ToString('o')
    }

    $file = Get-CloudConfigPath -CustomPath $ConfigPath
    $parent = Split-Path -Parent $file
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $cfg | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file -Encoding UTF8
    # DPAPI LocalMachine can be decrypted by any local account, so the file itself must be Admins/SYSTEM only.
    $secureMod = Join-Path -Path $PSScriptRoot -ChildPath 'SecureData.psm1'
    if (-not $ConfigPath -and (Test-Path -LiteralPath $secureMod)) {
        Import-Module $secureMod -Force
        Protect-NexoraSecretFile -Path $file
    }

    return [PSCustomObject]@{
        Success  = $true
        DeviceId = $resp.deviceId
        Message  = "Enrolled in NexoraKit Cloud ($ServerUrl) as device $($resp.deviceId)."
    }
}

function Disable-CloudEnrollment {
    [CmdletBinding()]
    param([string]$ConfigPath)

    $file = Get-CloudConfigPath -CustomPath $ConfigPath
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        try {
            $cfg = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.serverUrl -and $cfg.deviceId) {
                $secret = $null
                if ($cfg.deviceSecretProtected) {
                    Add-Type -AssemblyName System.Security
                    $plain = [System.Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($cfg.deviceSecretProtected), $null, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
                    $secret = [System.Text.Encoding]::UTF8.GetString($plain)
                } elseif ($cfg.deviceSecret) {
                    $secret = [string]$cfg.deviceSecret  # configs written before v1.0.1
                }
                $body = @{ deviceId = $cfg.deviceId; deviceSecret = $secret } | ConvertTo-Json
                Invoke-RestMethod -Uri "$($cfg.serverUrl)/api/agent/unenroll" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec 8 | Out-Null
            }
        } catch { }
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    }

    return [PSCustomObject]@{ Success = $true; Message = 'Unenrolled from NexoraKit Cloud. Local config removed.' }
}

Export-ModuleMember -Function @(
    'Get-CloudConfigPath',
    'Get-CloudEnrollmentStatus',
    'Test-CloudActionAllowed',
    'Get-CommandHmacSignature',
    'Test-CloudCommandSignature',
    'Enable-CloudEnrollment',
    'Disable-CloudEnrollment'
)
