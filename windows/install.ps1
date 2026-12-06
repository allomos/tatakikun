#Requires -RunAsAdministrator
[CmdletBinding()]
param([switch] $Unregister)
$ErrorActionPreference = 'Stop'
$target = Join-Path $env:ProgramFiles 'Tatakikun'
$dll = Join-Path $target 'TatakikunTsf.dll'
$reg = Join-Path $env:SystemRoot 'System32/regsvr32.exe'
if (-not [Environment]::Is64BitProcess) { throw 'Open native 64-bit PowerShell.' }

if ($Unregister) {
    if (Test-Path $dll) {
        $process = Start-Process $reg -ArgumentList ('/s /u "{0}"' -f $dll) -Wait -PassThru
        if ($process.ExitCode) { throw "Could not unregister Tatakikun ($($process.ExitCode))." }
    }
    Write-Host 'Tatakikun was unregistered. Installation files and learned choices are retained.'
    exit
}

if (-not (Test-Path "$PSScriptRoot/TatakikunTsf.dll")) { throw 'Extract the entire Tatakikun package first.' }
New-Item -ItemType Directory -Force $target | Out-Null
Copy-Item "$PSScriptRoot/*.dll", "$PSScriptRoot/packs" $target -Recurse -Force
$process = Start-Process $reg -ArgumentList ('/s "{0}"' -f $dll) -Wait -PassThru
if ($process.ExitCode) { throw "Could not register Tatakikun ($($process.ExitCode)). Verify the package architecture." }
Write-Host 'Tatakikun is installed. Select Tatakikun under English (United States) with Win+Space.'
