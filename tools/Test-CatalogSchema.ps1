<#
.SYNOPSIS
    Validates catalog/apps.json schema and officialDomain constraints for CI.
#>
[CmdletBinding()]
param(
    [string]$RootPath
)

$ErrorActionPreference = 'Stop'
if (-not $RootPath) { $RootPath = Split-Path -Parent $PSScriptRoot }
Import-Module (Join-Path $RootPath 'src\modules\Install.psm1') -Force

$catalogPath = Join-Path $RootPath 'catalog\apps.json'
$catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json

if ($catalog.Count -lt 80) {
    throw "Catalog must contain at least 80 apps (found $($catalog.Count))."
}

$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($app in $catalog) {
    if (-not $seen.Add($app.id)) {
        throw "Duplicate app ID found: $($app.id)"
    }
    foreach ($req in @('id', 'name', 'category', 'officialDomain', 'publisher', 'license')) {
        if ([string]::IsNullOrWhiteSpace($app.$req)) {
            throw "App '$($app.id)' is missing required field '$req'."
        }
    }
    if (-not ($app.redistributable -is [bool])) {
        throw "App '$($app.id)' must have boolean 'redistributable'."
    }
    if ($app.direct -and $app.direct.url) {
        if (-not (Test-OfficialDomainUrl -Url $app.direct.url -OfficialDomain $app.officialDomain)) {
            throw "App '$($app.id)' direct.url '$($app.direct.url)' does not match officialDomain '$($app.officialDomain)' over HTTPS."
        }
    }
}

Write-Host "Catalog schema & officialDomain check passed ($($catalog.Count) apps)." -ForegroundColor Green
