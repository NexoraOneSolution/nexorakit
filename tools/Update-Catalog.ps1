<#
.SYNOPSIS
    Refreshes SHA256 hashes for direct downloads in catalog/apps.json.
.DESCRIPTION
    Intended to run weekly in GitHub Actions to keep direct vendor download
    hashes up to date and open a PR when changes are detected.
#>
[CmdletBinding()]
param(
    [string]$RootPath = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $RootPath 'src\modules\Install.psm1') -Force

$catalogPath = Join-Path $RootPath 'catalog\apps.json'
$catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
$updated = 0

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

foreach ($app in $catalog) {
    if ($app.direct -and $app.direct.url -and (Test-OfficialDomainUrl -Url $app.direct.url -OfficialDomain $app.officialDomain)) {
        $tmpFile = Join-Path $env:TEMP ("nxk-cat-{0}.bin" -f $app.id)
        try {
            Invoke-WebRequest -Uri $app.direct.url -OutFile $tmpFile -UseBasicParsing -TimeoutSec 20
            $hash = (Get-FileHash -LiteralPath $tmpFile -Algorithm SHA256).Hash.ToUpperInvariant()
            if ($app.direct.sha256 -ne $hash) {
                $app.direct.sha256 = $hash
                $updated++
            }
        } catch {
            Write-Warning "Skipping $($app.id): $($_.Exception.Message)"
        } finally {
            if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
        }
    }
}

if ($updated -gt 0) {
    $catalog | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $catalogPath -Encoding UTF8
    Write-Host "Updated $updated direct download hash(es) in catalog/apps.json." -ForegroundColor Green
} else {
    Write-Host 'All direct download hashes are already up to date.' -ForegroundColor Cyan
}
