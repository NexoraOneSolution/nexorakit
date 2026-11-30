<#
.SYNOPSIS
    NexoraKit Software Catalog & Install Engine.
.DESCRIPTION
    Loads catalog/apps.json and presets, verifies official domains and
    downloaded installers (SHA256 / Authenticode), installs apps via
    winget -> choco -> verified direct download, skips already-installed apps,
    retries once on failure, and supports bulk updates.
#>

Import-Module (Join-Path -Path $PSScriptRoot -ChildPath 'Native.psm1')

function Get-CatalogRoot {
    [CmdletBinding()]
    param(
        [string]$RootPath
    )

    if ($RootPath) { return $RootPath }
    return (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
}

function Get-AppCatalog {
    [CmdletBinding()]
    param(
        [string]$RootPath,
        [string]$OSFamily = 'windows',
        [string]$Category,
        [string]$Search
    )

    $base = Get-CatalogRoot -RootPath $RootPath
    $catalogPath = Join-Path -Path $base -ChildPath 'catalog\apps.json'
    if (-not (Test-Path -LiteralPath $catalogPath)) {
        throw "Catalog file not found: $catalogPath"
    }

    $apps = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json

    if ($OSFamily) {
        $apps = @($apps | Where-Object { $_.os -contains $OSFamily.ToLowerInvariant() })
    }
    if ($Category -and $Category -ne 'All') {
        $apps = @($apps | Where-Object { $_.category -eq $Category })
    }
    if ($Search) {
        $q = $Search.Trim()
        $apps = @($apps | Where-Object {
            $_.name -like "*$q*" -or
            $_.id -like "*$q*" -or
            $_.description -like "*$q*" -or
            $_.category -like "*$q*"
        })
    }

    return @($apps)
}

function Get-CatalogCategories {
    [CmdletBinding()]
    param(
        [string]$RootPath,
        [string]$OSFamily = 'windows'
    )

    $apps = Get-AppCatalog -RootPath $RootPath -OSFamily $OSFamily
    return @($apps | Select-Object -ExpandProperty category -Unique)
}

function Get-BuiltInPresets {
    [CmdletBinding()]
    param(
        [string]$RootPath
    )

    $base = Get-CatalogRoot -RootPath $RootPath
    $presetsDir = Join-Path -Path $base -ChildPath 'catalog\presets'
    if (-not (Test-Path -LiteralPath $presetsDir)) {
        return @()
    }

    $presets = New-Object System.Collections.ArrayList
    $files = Get-ChildItem -Path $presetsDir -Filter '*.json' | Sort-Object Name
    foreach ($f in $files) {
        $obj = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        [void]$presets.Add($obj)
    }
    return @($presets)
}

function Get-PresetApps {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PresetName,
        [string]$RootPath,
        [string]$OSFamily = 'windows'
    )

    $catalog = Get-AppCatalog -RootPath $RootPath -OSFamily $OSFamily
    $targetPreset = $null

    if (Test-Path -LiteralPath $PresetName -PathType Leaf) {
        $targetPreset = Get-Content -LiteralPath $PresetName -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
        $presets = Get-BuiltInPresets -RootPath $RootPath
        $norm = $PresetName.Trim().ToLowerInvariant() -replace '\s+pc$', ''
        $targetPreset = $presets | Where-Object {
            $_.id.ToLowerInvariant() -eq $norm -or
            $_.name.ToLowerInvariant() -eq $PresetName.Trim().ToLowerInvariant() -or
            ($_.name.ToLowerInvariant() -replace '\s+pc$', '') -eq $norm
        } | Select-Object -First 1
    }

    if (-not $targetPreset) {
        throw "Preset '$PresetName' not found."
    }

    $idSet = @($targetPreset.apps)
    return @($catalog | Where-Object { $idSet -contains $_.id })
}

function Export-CustomPreset {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [string[]]$AppIds,
        [string]$Description = 'Custom NexoraKit preset'
    )

    $id = ($Name.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if (-not $id) { $id = 'custom' }

    $obj = [PSCustomObject]@{
        id          = $id
        name        = $Name
        description = $Description
        apps        = @($AppIds)
    }

    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $obj | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path -Encoding UTF8
    return $Path
}

function Import-CustomPreset {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [string]$RootPath,
        [string]$OSFamily = 'windows'
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Custom preset file not found: $Path"
    }

    return Get-PresetApps -PresetName $Path -RootPath $RootPath -OSFamily $OSFamily
}

function Test-OfficialDomainUrl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,
        [Parameter(Mandatory = $true)]
        [string]$OfficialDomain
    )

    try {
        $uri = [Uri]$Url
        if ($uri.Scheme -ne 'https') {
            return $false
        }
        $urlHost = $uri.Host.ToLowerInvariant()
        $domain  = $OfficialDomain.ToLowerInvariant()
        return ($urlHost -eq $domain -or $urlHost.EndsWith(".$domain"))
    } catch {
        return $false
    }
}

function Test-DownloadIntegrity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [string]$ExpectedSha256,
        [string]$ExpectedPublisher
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        return [PSCustomObject]@{ Valid = $false; Method = 'Missing'; Reason = 'File not found' }
    }

    if ($ExpectedSha256) {
        $actual = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash.ToUpperInvariant()
        $expected = $ExpectedSha256.Trim().ToUpperInvariant()
        if ($actual -eq $expected) {
            return [PSCustomObject]@{ Valid = $true; Method = 'SHA256'; Reason = "Matched $actual" }
        }
        return [PSCustomObject]@{ Valid = $false; Method = 'SHA256'; Reason = "Hash mismatch: expected $expected, got $actual" }
    }

    if (-not $ExpectedSha256 -and -not $ExpectedPublisher) {
        return [PSCustomObject]@{ Valid = $false; Method = 'None'; Reason = 'Neither SHA256 nor publisher specified for verification' }
    }

    $sig = Get-AuthenticodeSignature -LiteralPath $FilePath
    if ($sig.Status -ne 'Valid') {
        return [PSCustomObject]@{ Valid = $false; Method = 'Authenticode'; Reason = "Signature status is $($sig.Status)" }
    }

    if ($ExpectedPublisher) {
        $subject = $sig.SignerCertificate.Subject
        $escaped = [regex]::Escape($ExpectedPublisher)
        if ($subject -notmatch "(?:^|,\s*)(?:O|CN)=$escaped(?:\s*,|$)") {
            return [PSCustomObject]@{ Valid = $false; Method = 'Authenticode'; Reason = "Signer '$subject' does not match publisher '$ExpectedPublisher'" }
        }
    }

    return [PSCustomObject]@{ Valid = $true; Method = 'Authenticode'; Reason = "Valid signature ($($sig.SignerCertificate.Subject))" }
}

function Install-WingetIfMissing {
    [CmdletBinding()]
    param()

    if (Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue) {
        return $true
    }

    Write-Host '  [INFO] winget is missing. Installing Microsoft App Installer...' -ForegroundColor Cyan
    $tempBundle = Join-Path -Path $env:TEMP -ChildPath 'NexoraKit\Microsoft.DesktopAppInstaller.msixbundle'
    $parent = Split-Path -Parent $tempBundle
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri 'https://aka.ms/getwinget' -OutFile $tempBundle -UseBasicParsing
        Add-AppxPackage -Path $tempBundle -ErrorAction Stop
        return ($null -ne (Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue))
    } catch {
        Write-Warning "Failed to install winget automatically: $($_.Exception.Message)"
        return $false
    } finally {
        if (Test-Path -LiteralPath $tempBundle) {
            Remove-Item -LiteralPath $tempBundle -Force -ErrorAction SilentlyContinue
        }
    }
}

function Test-AppInstalled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$App
    )

    if ($App.winget -and (Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue)) {
        try {
            $out = (Invoke-NativeTool winget.exe @('list', '--id', $App.winget, '--exact', '--accept-source-agreements', '--disable-interactivity')).Output
            if ($LASTEXITCODE -eq 0 -and ($out -join "`n") -match [regex]::Escape($App.winget)) {
                return $true
            }
        } catch {
            # Continue to fallback
        }
    }

    if ($App.choco -and (Get-Command -Name 'choco.exe' -ErrorAction SilentlyContinue)) {
        try {
            $out = (Invoke-NativeTool choco.exe @('list', '--local-only', '--exact', $App.choco)).Output
            if ($LASTEXITCODE -eq 0 -and ($out -join "`n") -match [regex]::Escape($App.choco)) {
                return $true
            }
        } catch {
            # Ignore
        }
    }

    return $false
}

function Invoke-DirectAppInstall {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$App
    )

    if (-not $App.direct -or -not $App.direct.url) {
        return [PSCustomObject]@{ Success = $false; Message = 'No direct download configured' }
    }

    if (-not (Test-OfficialDomainUrl -Url $App.direct.url -OfficialDomain $App.officialDomain)) {
        return [PSCustomObject]@{ Success = $false; Message = "URL host does not match officialDomain '$($App.officialDomain)'" }
    }

    $dlDir = Join-Path -Path $env:TEMP -ChildPath 'NexoraKit\downloads'
    if (-not (Test-Path -LiteralPath $dlDir)) {
        New-Item -ItemType Directory -Path $dlDir -Force | Out-Null
    }

    $fileName = "$($App.id)-setup.exe"
    $outFile  = Join-Path -Path $dlDir -ChildPath $fileName

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $App.direct.url -OutFile $outFile -UseBasicParsing

        $check = Test-DownloadIntegrity -FilePath $outFile -ExpectedSha256 $App.direct.sha256 -ExpectedPublisher $App.publisher
        if (-not $check.Valid) {
            return [PSCustomObject]@{ Success = $false; Message = "Integrity check failed: $($check.Reason)" }
        }

        $argList = if ($App.direct.silentArgs) { $App.direct.silentArgs } else { '/S' }
        $proc = Start-Process -FilePath $outFile -ArgumentList $argList -Wait -PassThru -NoNewWindow
        if ($proc.ExitCode -eq 0 -or $proc.ExitCode -eq 3010) {
            return [PSCustomObject]@{ Success = $true; Message = "Direct install OK ($($check.Method))" }
        }
        return [PSCustomObject]@{ Success = $false; Message = "Installer exited with code $($proc.ExitCode)" }
    } catch {
        return [PSCustomObject]@{ Success = $false; Message = $_.Exception.Message }
    } finally {
        if (Test-Path -LiteralPath $outFile) {
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        }
    }
}

function Install-SingleApp {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$App,
        [switch]$Force,
        [string]$RootPath
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    if (-not $Force -and (Test-AppInstalled -App $App)) {
        $sw.Stop()
        return [PSCustomObject]@{
            Id              = $App.id
            Name            = $App.name
            Method          = 'Detected'
            Status          = 'Skipped'
            Message         = 'Already installed'
            DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        }
    }

    # 0. Try Offline Pack first if packages\ exists
    $base = Get-CatalogRoot -RootPath $RootPath
    $offlineMod = Join-Path -Path $PSScriptRoot -ChildPath 'Offline.psm1'
    if (Test-Path -LiteralPath $offlineMod) {
        Import-Module $offlineMod -Force
        if (Test-OfflinePackAvailable -RootPath $base) {
            $offRes = Install-OfflineApp -AppId $App.id -AppName $App.name -RootPath $base
            if ($offRes.Found) {
                $sw.Stop()
                return [PSCustomObject]@{
                    Id              = $App.id
                    Name            = $App.name
                    Method          = 'Offline'
                    Status          = if ($offRes.Success) { 'OK' } else { 'Failed' }
                    Message         = $offRes.Message
                    DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
                }
            }
            # If not found in offline pack, fall through to online sources!
        }
    }

    $maxAttempts = 2
    $lastError = 'No compatible install method available'
    $usedMethod = 'None'

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        # 1. Try winget
        if ($App.winget -and (Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue)) {
            $usedMethod = 'winget'
            [void](Invoke-NativeTool winget.exe @('install', '--id', $App.winget, '--exact', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'))
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
                $sw.Stop()
                return [PSCustomObject]@{
                    Id              = $App.id
                    Name            = $App.name
                    Method          = 'winget'
                    Status          = 'OK'
                    Message         = if ($attempt -gt 1) { 'Installed on retry' } else { 'Installed' }
                    DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
                }
            }
            $lastError = "winget exit code $LASTEXITCODE"
        }

        # 2. Try choco
        if ($App.choco -and (Get-Command -Name 'choco.exe' -ErrorAction SilentlyContinue)) {
            $usedMethod = 'choco'
            [void](Invoke-NativeTool choco.exe @('install', $App.choco, '-y', '--no-progress'))
            if ($LASTEXITCODE -eq 0) {
                $sw.Stop()
                return [PSCustomObject]@{
                    Id              = $App.id
                    Name            = $App.name
                    Method          = 'choco'
                    Status          = 'OK'
                    Message         = if ($attempt -gt 1) { 'Installed on retry' } else { 'Installed' }
                    DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
                }
            }
            $lastError = "choco exit code $LASTEXITCODE"
        }

        # 3. Try direct official download
        if ($App.direct -and $App.direct.url) {
            $usedMethod = 'direct'
            $res = Invoke-DirectAppInstall -App $App
            if ($res.Success) {
                $sw.Stop()
                return [PSCustomObject]@{
                    Id              = $App.id
                    Name            = $App.name
                    Method          = 'direct'
                    Status          = 'OK'
                    Message         = $res.Message
                    DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
                }
            }
            $lastError = $res.Message
        }
    }

    $sw.Stop()
    return [PSCustomObject]@{
        Id              = $App.id
        Name            = $App.name
        Method          = $usedMethod
        Status          = 'Failed'
        Message         = $lastError
        DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    }
}

function Invoke-AppInstallQueue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject[]]$Apps,
        [switch]$Force,
        [scriptblock]$OnProgress
    )

    [void](Install-WingetIfMissing)

    $results = New-Object System.Collections.Generic.List[object]
    $total = $Apps.Count
    $idx = 0

    foreach ($app in $Apps) {
        $idx++
        if ($OnProgress) {
            & $OnProgress $idx $total $app 'Installing' $null
        }

        $res = Install-SingleApp -App $app -Force:$Force
        $results.Add($res)

        if ($OnProgress) {
            & $OnProgress $idx $total $app $res.Status $res
        }
    }

    return $results.ToArray()
}

function Invoke-UpdateAllApps {
    [CmdletBinding()]
    param()

    $wingetOk = Install-WingetIfMissing
    if (-not $wingetOk) {
        return [PSCustomObject]@{ Success = $false; Message = 'winget is not available on this system.' }
    }

    [void](Invoke-NativeTool winget.exe @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'))
    $code = $LASTEXITCODE

    if (Get-Command -Name 'choco.exe' -ErrorAction SilentlyContinue) {
        & choco.exe upgrade all -y --no-progress | Out-Null
    }

    return [PSCustomObject]@{
        Success = ($code -eq 0)
        Message = if ($code -eq 0) { 'All winget packages upgraded successfully.' } else { "winget upgrade finished with exit code $code." }
    }
}

Export-ModuleMember -Function @(
    'Get-AppCatalog',
    'Get-CatalogCategories',
    'Get-BuiltInPresets',
    'Get-PresetApps',
    'Export-CustomPreset',
    'Import-CustomPreset',
    'Test-OfficialDomainUrl',
    'Test-DownloadIntegrity',
    'Install-WingetIfMissing',
    'Test-AppInstalled',
    'Install-SingleApp',
    'Invoke-AppInstallQueue',
    'Invoke-UpdateAllApps'
)
