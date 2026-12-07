# Installs or removes the System Sound engine. Run as administrator.
#   Install-OpusEngine.ps1                       install files and register the engine
#   Install-OpusEngine.ps1 -Device default       also enable it on the default output
#   Install-OpusEngine.ps1 -Uninstall            remove it from all devices and from the system
param(
	[string]$Source = (Join-Path (Split-Path $PSScriptRoot -Parent) "x64\Release"),
	[string]$Target = "$env:ProgramFiles\EqualizerOpus",
	[string[]]$Device = @(),
	[switch]$Uninstall
)
$ErrorActionPreference = "Stop"
$dll = "EqualizerOpusAPO.dll"
$tool = "OpusDevice.exe"
$files = @($dll, $tool)
# left by versions built on the Equalizer APO code; the own engine needs none of them
$obsolete = @("sndfile.dll", "fftw3f.dll", "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")
$regKey = "SOFTWARE\EqualizerOpus"
$regPath = "HKLM\$regKey"

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw "Execute este script como administrador." }

function Invoke-Tool([string[]]$Arguments) {
	& "$Target\$tool" @Arguments
	if ($LASTEXITCODE -ne 0) { throw "$tool $($Arguments -join ' ') terminou com codigo $LASTEXITCODE" }
}

function Invoke-EngineRegistration([switch]$Remove) {
	$arguments = @("/s", ('"' + (Join-Path $Target $dll) + '"'))
	if ($Remove) { $arguments = @("/u") + $arguments }
	$process = Start-Process -FilePath "$env:SystemRoot\System32\regsvr32.exe" -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden
	if ($process.ExitCode -ne 0) { throw "regsvr32 falhou ($($process.ExitCode))" }
}

function Invoke-WithAudioStopped([scriptblock]$Action) {
	$restart = (Get-Service -Name AudioSrv).Status -eq 'Running'
	if ($restart) { Stop-Service -Name AudioSrv -Force }
	try {
		& $Action
	} finally {
		if ($restart) { Start-Service -Name AudioSrv }
	}
}

function Test-EngineRegistration([string]$ValueName) {
	$root = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
	try {
		$key = $root.OpenSubKey($regKey)
		if ($null -eq $key) { return $false }
		try {
			return (-not $ValueName) -or ($key.GetValueNames() -contains $ValueName)
		} finally {
			$key.Dispose()
		}
	} finally {
		$root.Dispose()
	}
}

if ($Uninstall) {
	if (Test-Path -LiteralPath "$Target\$tool") { Invoke-Tool @("uninstall", "all") }
	Invoke-WithAudioStopped {
		if (Test-Path -LiteralPath "$Target\$dll") { Invoke-EngineRegistration -Remove }
		if (Test-EngineRegistration) {
			& reg.exe delete $regPath /f /reg:64 | Out-Null
			if ($LASTEXITCODE -ne 0) { throw "falha ao remover $regPath" }
		}
		foreach ($file in $files + $obsolete) {
			$path = Join-Path $Target $file
			if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
		}
	}
	"Motor removido. A pasta $Target\config foi mantida com suas configuracoes."
	return
}

foreach ($f in $files) { if (-not (Test-Path -LiteralPath "$Source\$f" -PathType Leaf)) { throw "Arquivo ausente em ${Source}: $f (rode Engine\Build-Engine.ps1)" } }

New-Item -ItemType Directory -Force "$Target\config" | Out-Null
$changedFiles = @($files | Where-Object {
	$destination = Join-Path $Target $_
	-not (Test-Path -LiteralPath $destination -PathType Leaf) -or
		(Get-FileHash -LiteralPath $destination).Hash -ne (Get-FileHash -LiteralPath (Join-Path $Source $_)).Hash
})
$oldFiles = @($obsolete | Where-Object { Test-Path -LiteralPath (Join-Path $Target $_) -PathType Leaf })
$replaceFiles = {
	foreach ($file in $changedFiles) {
		Copy-Item -LiteralPath (Join-Path $Source $file) -Destination (Join-Path $Target $file) -Force
	}
	foreach ($file in $oldFiles) { Remove-Item -LiteralPath (Join-Path $Target $file) -Force }
}
if (($changedFiles.Count + $oldFiles.Count) -gt 0 -and (Test-Path -LiteralPath "$Target\$dll")) {
	Invoke-WithAudioStopped $replaceFiles
} else {
	& $replaceFiles
}

# The engine reads config files as plain UTF-8: a byte order mark would glue
# itself to the first command ("Include") and silently disable the equalizer.
# Set-Content -Encoding utf8 writes that mark on Windows PowerShell 5.1.
$utf8 = New-Object System.Text.UTF8Encoding($false)
$config = "$Target\config\config.txt"
if (-not (Test-Path $config)) {
	[IO.File]::WriteAllText($config, "Include: opus.txt`r`n", $utf8)
}
if (-not (Test-Path "$Target\config\opus.txt")) { [IO.File]::WriteAllText("$Target\config\opus.txt", "Preamp: 0 dB`r`n", $utf8) }
# repair files written with a byte order mark by earlier versions of this script
foreach ($file in $config, "$Target\config\opus.txt") {
	$bytes = [IO.File]::ReadAllBytes($file)
	if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
		$rest = New-Object byte[] ($bytes.Length - 3)
		[Array]::Copy($bytes, 3, $rest, 0, $rest.Length)
		[IO.File]::WriteAllBytes($file, $rest)
	}
}
# the interface runs without elevation and writes its filters here
& icacls.exe "$Target\config" /grant "*S-1-5-32-545:(OI)(CI)M" /T /Q | Out-Null
if ($LASTEXITCODE -ne 0) { throw "falha ao configurar a permissao para editar os filtros" }

# reg.exe: the PowerShell registry provider is refused here on some systems
$values = @(@("InstallPath", $Target), @("ConfigPath", "$Target\config"))
if (-not (Test-EngineRegistration "EnableTrace")) { $values += ,@("EnableTrace", "false") }
foreach ($v in $values) {
	& reg.exe add $regPath /v $v[0] /t REG_SZ /d $v[1] /f /reg:64 | Out-Null
	if ($LASTEXITCODE -ne 0) { throw "falha ao gravar $regPath\$($v[0])" }
}

Invoke-EngineRegistration

"Motor instalado em $Target."
& "$Target\$tool" status
if ($Device.Count -gt 0) { Invoke-Tool (@("install") + $Device) }
