# Run from a native x64 or ARM64 Visual Studio Developer PowerShell with Swift on PATH.
[CmdletBinding()]
param(
    [string] $Packs,
    [string] $Output
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
if (-not $Packs) { $Packs = Join-Path $root 'build/packs' }
if (-not $Output) { $Output = Join-Path $root 'dist/tatakikun-ime' }
$Packs = (Resolve-Path $Packs).Path
foreach ($lang in 'en', 'zh', 'ja') {
    if (-not (Test-Path "$Packs/$lang/$lang.ttkd" -PathType Leaf)) { throw "Missing language pack: $lang" }
}
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force $Output | Out-Null
Push-Location $root
try {
    swift build -c release --product TatakikunEngine
    if ($LASTEXITCODE) { throw "Swift engine build failed ($LASTEXITCODE)." }
    $bin = swift build -c release --show-bin-path
    if ($LASTEXITCODE) { throw "Could not locate the Swift engine ($LASTEXITCODE)." }
    Copy-Item "$bin/TatakikunEngine.dll" $Output -Force
} finally { Pop-Location }

$swift = (Get-Command swift.exe -CommandType Application).Source
$toolchain = Split-Path (Split-Path (Split-Path $swift))
$swiftRoot = Split-Path (Split-Path $toolchain)
$runtimes = Join-Path $swiftRoot 'Runtimes'
if (-not (Test-Path $runtimes)) { $runtimes = "$env:LOCALAPPDATA/Programs/Swift/Runtimes" }
$runtime = Get-ChildItem "$runtimes/*/usr/bin" -Directory | Where-Object {
    Test-Path (Join-Path $_.FullName 'swiftCore.dll')
} | Sort-Object Name -Descending | Select-Object -First 1
if (-not $runtime) { throw "Could not locate the Swift runtime next to $swift." }
Copy-Item "$($runtime.FullName)/*.dll" $Output -Force
# Swift links the dynamic VC runtime. Package its architecture-matched redistributable DLLs
# so the input method also works on a PC without developer tooling.
$redist = Join-Path $env:VCToolsRedistDir $env:VSCMD_ARG_TGT_ARCH
$crt = Get-ChildItem $redist -Directory -Filter 'Microsoft.VC*.CRT' | Where-Object {
    Test-Path (Join-Path $_.FullName 'vcruntime140.dll')
} | Sort-Object Name -Descending | Select-Object -First 1
if (-not $crt) { throw "Could not locate the Visual C++ Redistributable in $redist." }
Copy-Item "$($crt.FullName)/*.dll" $Output -Force

$work = Join-Path ([IO.Path]::GetTempPath()) ('tatakikun-build-' + [guid]::NewGuid())
New-Item -ItemType Directory $work | Out-Null
Push-Location $work
try {
    $sources = 'Candidates.cpp', 'Engine.cpp', 'Registration.cpp', 'Service.cpp' | ForEach-Object { Join-Path $PSScriptRoot $_ }
    $flags = '/nologo', '/LD', '/MT', '/EHsc', '/std:c++17', '/permissive-', '/utf-8',
             '/DUNICODE', '/D_UNICODE', '/DNOMINMAX', '/O2', '/W4'
    & cl.exe @flags @sources /link "/OUT:$Output/TatakikunTsf.dll" "/DEF:$PSScriptRoot/TatakikunTsf.def" ole32.lib oleaut32.lib advapi32.lib user32.lib gdi32.lib shell32.lib uuid.lib
    if ($LASTEXITCODE) { throw "TSF build failed ($LASTEXITCODE)." }
} finally {
    Pop-Location
    Remove-Item -Recurse -Force $work
}
foreach ($lang in 'en', 'zh', 'ja') {
    New-Item -ItemType Directory -Force "$Output/packs/$lang" | Out-Null
    Copy-Item "$Packs/$lang/$lang.ttkd", "$Packs/$lang/LICENSE.txt" "$Output/packs/$lang" -Force
}
Copy-Item "$PSScriptRoot/install.ps1", "$PSScriptRoot/README.md" $Output -Force
