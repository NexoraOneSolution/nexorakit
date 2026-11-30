$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$module = Join-Path $root 'src\modules\Printers.psm1'
Import-Module $module -Force

Describe 'Printer tools' {
    It 'lists printer status, default, queue and reported supply levels' {
        InModuleScope Printers {
            $script:testPrinter = [PSCustomObject]@{
                Name = 'Office Printer'
                DriverName = 'HP Universal Printing PCL 6'
                PrinterStatus = 3
                Status = 'OK'
                WorkOffline = $false
                Default = $true
            }
            Mock Get-CimInstance { return $script:testPrinter }
            Mock Get-PrintJob { return @([PSCustomObject]@{ ID = 1 }, [PSCustomObject]@{ ID = 2 }) }
            Mock Get-PrinterProperty {
                return @(
                    [PSCustomObject]@{ PropertyName = 'InkLevel'; Value = 68 },
                    [PSCustomObject]@{ PropertyName = 'TonerLevel'; Value = '42%' }
                )
            }

            $printers = @(Get-NexoraPrinterList)

            $printers.Count | Should Be 1
            $printers[0].name | Should Be 'Office Printer'
            $printers[0].status | Should Be 'Idle'
            $printers[0].isDefault | Should Be $true
            $printers[0].queueLength | Should Be 2
            $printers[0].inkLevel | Should Be 68
            $printers[0].tonerLevel | Should Be 42
        }
    }

    It 'clears only jobs from the named printer' {
        InModuleScope Printers {
            $script:testPrinter = [PSCustomObject]@{ Name = 'Office Printer' }
            Mock Get-CimInstance { return $script:testPrinter }
            Mock Get-PrintJob { return @([PSCustomObject]@{ ID = 1 }, [PSCustomObject]@{ ID = 2 }) }
            Mock Remove-PrintJob {}

            $result = Invoke-NexoraPrinterAction -Action 'clear-queue' -Name 'Office Printer'

            $result.Success | Should Be $true
            $result.Message | Should Match 'Cleared 2 queued print jobs'
            Assert-MockCalled Remove-PrintJob -Times 2 -Exactly
        }
    }

    It 'prints a test page only when Windows reports success' {
        InModuleScope Printers {
            $script:testPrinter = [PSCustomObject]@{ Name = 'Office Printer' }
            Mock Get-CimInstance { return $script:testPrinter }
            Mock Invoke-PrinterCimMethod { return [PSCustomObject]@{ ReturnValue = 0 } }

            $result = Invoke-NexoraPrinterAction -Action 'print-test-page' -Name 'Office Printer'

            $result.Success | Should Be $true
        }
    }

    It 'verifies a printer became the default after changing it' {
        InModuleScope Printers {
            $script:testPrinter = [PSCustomObject]@{ Name = 'Office Printer'; Default = $false }
            Mock Get-CimInstance { return $script:testPrinter }
            Mock Invoke-PrinterCimMethod {
                $script:testPrinter.Default = $true
                return [PSCustomObject]@{ ReturnValue = 0 }
            }

            $result = Invoke-NexoraPrinterAction -Action 'set-default' -Name 'Office Printer'

            $result.Success | Should Be $true
            $result.Message | Should Match 'is now the default'
        }
    }

    It 'opens printer maintenance through the native-tool helper' {
        InModuleScope Printers {
            $script:testPrinter = [PSCustomObject]@{ Name = 'Office Printer' }
            Mock Get-CimInstance { return $script:testPrinter }
            Mock Invoke-NativeTool { return [PSCustomObject]@{ ExitCode = 0; Errors = @() } }

            $result = Invoke-NexoraPrinterAction -Action 'open-maintenance' -Name 'Office Printer'

            $result.Success | Should Be $true
            Assert-MockCalled Invoke-NativeTool -Times 1 -Exactly
        }
    }

    It 'rejects printers that are not installed' {
        InModuleScope Printers {
            Mock Get-CimInstance {}
            { Invoke-NexoraPrinterAction -Action 'clear-queue' -Name 'Unknown Printer' } | Should Throw
        }
    }

    It 'rejects an action outside the allowlisted set' {
        InModuleScope Printers {
            { Invoke-NexoraPrinterAction -Action 'start-process' -Name 'Office Printer' } | Should Throw
        }
    }
}
