<#
.SYNOPSIS
    Runs Windows command-line tools safely from NexoraKit modules.
.DESCRIPTION
    Windows PowerShell 5.1 turns ANY text a native tool writes to stderr into a
    terminating error when $ErrorActionPreference is 'Stop' and stderr is redirected
    (2>&1 or 2>$null). winget, pnputil, netsh, powercfg, dism and cscript all write
    progress or warnings to stderr, which made installs and other tools fail when
    run from the desktop app. Use Invoke-NativeTool for every native call.
#>

function Invoke-NativeTool {
    <#
    .OUTPUTS
        PSCustomObject: ExitCode (int), Output (string[] stdout), Errors (string[] stderr)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$FilePath,
        [Parameter(Position = 1)][string[]]$ArgumentList = @()
    )

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $stdout = New-Object System.Collections.Generic.List[string]
    $stderr = New-Object System.Collections.Generic.List[string]
    $code = -1
    try {
        & $FilePath @ArgumentList 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) { $stderr.Add($_.ToString()) }
            else { $stdout.Add([string]$_) }
        }
        $code = $LASTEXITCODE
    } catch {
        $stderr.Add($_.Exception.Message)
    } finally {
        $ErrorActionPreference = $previous
    }
    return [PSCustomObject]@{ ExitCode = $code; Output = $stdout.ToArray(); Errors = $stderr.ToArray() }
}

Export-ModuleMember -Function 'Invoke-NativeTool'
