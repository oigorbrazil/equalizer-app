[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$AutoItRoot,

    [Parameter(Mandatory)]
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$sourceDirectory = Join-Path $PSScriptRoot 'Peace'
$sourceFile = Join-Path $sourceDirectory 'Peace.au3'
$iconFile = Join-Path $sourceDirectory 'Images/icon.ico'
$checker = Join-Path $AutoItRoot 'Au3Check.exe'
$compiler = Join-Path $AutoItRoot 'Aut2Exe/Aut2exe.exe'

& (Join-Path $PSScriptRoot 'Spectrum/Build-Spectrum.ps1') | Out-Null		# embedded in the program (FileInstall)
& $checker -q $sourceFile
if ($LASTEXITCODE -ne 0) {
    throw "Au3Check returned $LASTEXITCODE."
}

$outputFolder = New-Item -ItemType Directory -Path $OutputDirectory -Force
$program = Join-Path $outputFolder.FullName 'SystemSound.exe'
$arguments = @(
    '/in', ('"' + $sourceFile + '"')
    '/out', ('"' + $program + '"')
    '/icon', ('"' + $iconFile + '"')
    '/comp', '2'
    '/nopack'
)
$compilation = Start-Process -FilePath $compiler -ArgumentList $arguments -WorkingDirectory $sourceDirectory -WindowStyle Hidden -Wait -PassThru
if ($compilation.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $program -PathType Leaf)) {
    throw "Aut2Exe returned $($compilation.ExitCode)."
}
Get-Item -LiteralPath $program
