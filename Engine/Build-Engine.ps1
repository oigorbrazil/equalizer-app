# Builds the Equalizer Opus engine (EqualizerOpusAPO.dll and OpusDevice.exe) for x64.
# Run Prepare-Deps.ps1 once before.
param([string]$Configuration = "Release", [string]$Targets = "Common;EqualizerAPO;OpusDevice", [string]$Deps = "$env:LOCALAPPDATA\opus-engine-deps")
$ErrorActionPreference = "Stop"
$repo = Split-Path $PSScriptRoot -Parent
$env:PATH = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer;$env:PATH"
$vs = & vswhere.exe -latest -products * -property installationPath
$bat = "$env:TEMP\opus-engine-build.cmd"
@"
call "$vs\Common7\Tools\VsDevCmd.bat" -arch=x64 >nul
msbuild "$repo\EqualizerOpus.sln" /nologo /v:minimal /m /t:$Targets /p:Configuration=$Configuration /p:Platform=x64 /p:OpusDeps="$Deps\x64"
"@ | Set-Content $bat -Encoding ascii
$ErrorActionPreference = "Continue"
cmd /c "`"$bat`"" 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match 'error|warning C4|->' } | Select-Object -Last 40
if ($LASTEXITCODE -ne 0) { throw "msbuild falhou ($LASTEXITCODE)" }
$out = "$repo\x64\$Configuration"
Copy-Item "$Deps\x64\bin\*.dll" $out -Force
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC143.CRT" -Directory | Select-Object -Last 1
foreach ($d in "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll") { Copy-Item "$($crt.FullName)\$d" $out -Force }
Get-ChildItem $out -Include *.dll, *.exe -Recurse | Select-Object Name, Length, LastWriteTime


