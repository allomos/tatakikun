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

$packageDll = Join-Path $PSScriptRoot 'TatakikunTsf.dll'
if (-not (Test-Path $packageDll -PathType Leaf) -or
    -not (Test-Path "$PSScriptRoot/TatakikunEngine.dll" -PathType Leaf)) {
    throw 'Extract the entire Tatakikun package first.'
}
$processor = Get-CimInstance Win32_Processor | Select-Object -First 1
$nativeMachine = switch ($processor.Architecture) { 9 { 0x8664 } 12 { 0xAA64 } default { 0 } }
$reader = [IO.BinaryReader]::new([IO.File]::OpenRead($packageDll))
try {
    $reader.BaseStream.Position = 0x3c
    $reader.BaseStream.Position = $reader.ReadInt32()
    if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $nativeMachine) {
        throw 'Use the Tatakikun package that matches this PC (x64 or ARM64).'
    }
} finally { $reader.Dispose() }
New-Item -ItemType Directory -Force $target | Out-Null
Copy-Item "$PSScriptRoot/*.dll", "$PSScriptRoot/packs" $target -Recurse -Force
$process = Start-Process $reg -ArgumentList ('/s "{0}"' -f $dll) -Wait -PassThru
if ($process.ExitCode) { throw "Could not register Tatakikun ($($process.ExitCode)). Verify the package architecture." }
Write-Host 'Tatakikun is installed. Select Tatakikun under English (United States) with Win+Space.'
