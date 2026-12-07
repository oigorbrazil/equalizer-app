# Builds the System Sound engine for x64 from OpusEngine\ (no external libraries):
#   EqualizerOpusAPO.dll  audio effect loaded by Windows
#   OpusDevice.exe        enables the effect on audio devices
# and runs the engine tests. Output: x64\Release (static runtime, no extra DLLs).
[CmdletBinding()]
param([string]$Output, [switch]$SkipTests)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
if (-not $Output) { $Output = Join-Path $repo 'x64\Release' }
$env:PATH = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer;$env:PATH"
$vs = & vswhere.exe -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio com as ferramentas C++ não foi encontrado.' }

$engine = Join-Path $repo 'OpusEngine'
$windows = Join-Path $engine 'Windows'
$work = (New-Item -ItemType Directory -Force -Path (Join-Path $env:TEMP 'opus-engine-build')).FullName
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$core = "`"$engine\OpusDsp.cpp`" `"$engine\OpusConfig.cpp`" `"$engine\OpusProcessor.cpp`""
$flags = '/nologo /std:c++17 /O2 /MT /EHsc /W4 /permissive- /DUNICODE /D_UNICODE /guard:cf /Qspectre-'
$script = Join-Path $work 'build.cmd'
$tests = if ($SkipTests) { '' } else {
@"
cl $flags "$engine\Tests\EngineTests.cpp" $core /Fe:engine-tests.exe || exit /b 1
.\engine-tests.exe || exit /b 1
"@ }
@"
@echo off
call "$vs\Common7\Tools\VsDevCmd.bat" -arch=x64 -host_arch=x64 >nul
cd /d "$work"
$tests
rc /nologo /fo apo.res "$windows\OpusVersion.rc" || exit /b 1
cl $flags /LD "$windows\OpusApo.cpp" $core apo.res /Fe:"$Output\EqualizerOpusAPO.dll" /link /DEF:"$windows\OpusApo.def" /guard:cf /NODEFAULTLIB:atls.lib audiobaseprocessingobject.lib audiomediatypecrt.lib audioeng.lib legacy_stdio_definitions.lib ole32.lib advapi32.lib || exit /b 1
rc /nologo /fo tool.res /dOPUS_TOOL "$windows\OpusVersion.rc" || exit /b 1
cl $flags "$windows\OpusDevice.cpp" tool.res /Fe:"$Output\OpusDevice.exe" /link /guard:cf ole32.lib advapi32.lib shell32.lib || exit /b 1
"@ | Set-Content -LiteralPath $script -Encoding ascii
cmd /c "`"$script`""
if ($LASTEXITCODE -ne 0) { throw "a compilação do motor falhou ($LASTEXITCODE)." }
foreach ($leftover in 'EqualizerOpusAPO.lib', 'EqualizerOpusAPO.exp') { Remove-Item -LiteralPath (Join-Path $Output $leftover) -ErrorAction SilentlyContinue }
Get-Item -LiteralPath (Join-Path $Output 'EqualizerOpusAPO.dll'), (Join-Path $Output 'OpusDevice.exe') | Select-Object Name, Length, LastWriteTime
