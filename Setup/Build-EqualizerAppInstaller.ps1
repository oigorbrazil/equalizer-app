[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$AutoItRoot,
    [Parameter(Mandatory)][string]$MakeNsis,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$EngineDirectory = (Join-Path (Split-Path $PSScriptRoot -Parent) 'x64/Release')
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$nsis = (Resolve-Path -LiteralPath $MakeNsis).Path
$engine = (Resolve-Path -LiteralPath $EngineDirectory).Path
$audioFiles = 'EqualizerOpusAPO.dll','OpusDevice.exe','sndfile.dll','fftw3f.dll','msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll'
foreach ($file in $audioFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $engine $file) -PathType Leaf)) {
        throw "Arquivo do motor ausente: $file. Compile com Engine/Build-Engine.ps1."
    }
}

$output = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
$stage = (New-Item -ItemType Directory -Path (Join-Path $output ('.build-' + [guid]::NewGuid()))).FullName
$definition = Join-Path $PSScriptRoot 'EqualizerApp.nsi'
try {
    $frontend = & (Join-Path $repo 'PeaceFrontend/Build-Opus.ps1') -AutoItRoot $AutoItRoot -OutputDirectory $stage
    $version = $frontend.VersionInfo.FileVersion
    if ($version -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Versão inválida no executável: $version" }
    $engineSetup = Join-Path $stage 'EngineSetup.exe'
    $setup = Join-Path $stage 'EqualizerApp-Setup-x64.exe'
    $common = @('/INPUTCHARSET','UTF8','/V3','/WX',"/DPROJECT_ROOT=$repo","/DAPP_VERSION=$version")

    & $nsis @common /DENGINE_STAGE "/DENGINE_FILES=$engine" "/DSETUP_OUTPUT=$engineSetup" $definition | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Falha ao gerar o pacote do motor ($LASTEXITCODE)." }

    & $nsis @common "/DAPP_BINARY=$($frontend.FullName)" "/DENGINE_SETUP=$engineSetup" "/DSETUP_OUTPUT=$setup" $definition | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Falha ao gerar o instalador ($LASTEXITCODE)." }

    $artifact = Join-Path $output 'EqualizerApp-Setup-x64.exe'
    Copy-Item -LiteralPath $setup -Destination $artifact -Force
    Get-Item -LiteralPath $artifact
} finally {
    $stagePath = (Resolve-Path -LiteralPath $stage).Path
    if ([IO.Path]::GetDirectoryName($stagePath) -eq $output -and [IO.Path]::GetFileName($stagePath) -like '.build-*') {
        Remove-Item -LiteralPath $stagePath -Recurse -Force
    }
}
