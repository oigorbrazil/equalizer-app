# Builds OpusSpectrum.dll (x86, static runtime) next to Peace.au3, which embeds it with FileInstall.
[CmdletBinding()]
param([string]$OutputFile)
$ErrorActionPreference = 'Stop'
if (-not $OutputFile) { $OutputFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'Peace\OpusSpectrum.dll' }
$env:PATH = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer;$env:PATH"
$vs = & vswhere.exe -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio com as ferramentas C++ não foi encontrado.' }
$source = Join-Path $PSScriptRoot 'OpusSpectrum.cpp'
$work = New-Item -ItemType Directory -Force -Path (Join-Path $env:TEMP 'opus-spectrum-build')
$script = Join-Path $work.FullName 'build.cmd'
@"
@echo off
call "$vs\Common7\Tools\VsDevCmd.bat" -arch=x86 >nul
cd /d "$($work.FullName)"
cl /nologo /std:c++17 /O2 /MT /EHsc /W4 /LD "$source" /Fe:"$OutputFile" /link ole32.lib
"@ | Set-Content -LiteralPath $script -Encoding ascii
cmd /c "`"$script`""
if ($LASTEXITCODE -ne 0) { throw "cl falhou ($LASTEXITCODE)." }
Remove-Item -LiteralPath ([IO.Path]::ChangeExtension($OutputFile,'.lib')),([IO.Path]::ChangeExtension($OutputFile,'.exp')) -ErrorAction SilentlyContinue
Get-Item -LiteralPath $OutputFile
