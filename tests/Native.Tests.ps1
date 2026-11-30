$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
Import-Module (Join-Path $root 'src\modules\Native.psm1') -Force

Describe 'Invoke-NativeTool (native tools that write to stderr)' {
    It 'does not throw when a tool writes to stderr while ErrorActionPreference is Stop' {
        $ErrorActionPreference = 'Stop'
        $r = Invoke-NativeTool cmd.exe @('/c', 'echo out-line & echo progress-noise 1>&2 & exit 0')
        $r.ExitCode | Should Be 0
        ($r.Output -join '') | Should Match 'out-line'
        ($r.Errors -join '') | Should Match 'progress-noise'
    }

    It 'returns the exit code and sets LASTEXITCODE' {
        $r = Invoke-NativeTool cmd.exe @('/c', 'exit 7')
        $r.ExitCode | Should Be 7
        $LASTEXITCODE | Should Be 7
    }

    It 'reports a missing program instead of throwing' {
        $r = Invoke-NativeTool 'nexorakit-no-such-tool.exe'
        $r.ExitCode | Should Be -1
        @($r.Errors).Count | Should BeGreaterThan 0
    }

    It 'is used for every native tool call in the engine (no raw 2>&1 / 2>$null)' {
        $offenders = Get-ChildItem (Join-Path $root 'src') -Recurse -Include *.ps1, *.psm1 |
            Select-String -Pattern '&\s+[\w.]+\.exe\b[^|\r\n]*2>(&1|\$null)'
        @($offenders).Count | Should Be 0
    }
}
