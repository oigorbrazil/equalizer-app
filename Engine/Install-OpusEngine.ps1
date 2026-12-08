# Installs or removes the System Sound engine. Run as administrator.
#   Install-OpusEngine.ps1                       install files and register the engine
#   Install-OpusEngine.ps1 -Device default       also enable it on the default output
#   Install-OpusEngine.ps1 -Uninstall            remove it from all devices and from the system
param(
	[string]$Source = (Join-Path (Split-Path $PSScriptRoot -Parent) "x64\Release"),
	[string]$Target = "$env:ProgramFiles\System Sound",
	[string[]]$Device = @(),
	[switch]$Uninstall
)
$ErrorActionPreference = "Stop"
$dll = "SystemSoundAPO.dll"
$tool = "OpusDevice.exe"
$files = @($dll, $tool)
# left by versions built on the Equalizer APO code; the own engine needs none of them
$obsolete = @("sndfile.dll", "fftw3f.dll", "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")
$regKey = "SOFTWARE\SystemSound"
$regPath = "HKLM\$regKey"
# the same engine, installed under its earlier name (Equalizer Opus): moved here on install
$legacyKey = "SOFTWARE\EqualizerOpus"
$legacyPath = "HKLM\$legacyKey"
$legacyFiles = @("EqualizerOpusAPO.dll", $tool, "UninstallEngine.exe")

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

function Test-EngineRegistration([string]$ValueName, [string]$KeyName = $regKey) {
	$root = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
	try {
		$key = $root.OpenSubKey($KeyName)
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

function Get-LegacyFolder {
	if (-not (Test-EngineRegistration "InstallPath" $legacyKey)) { return $null }
	$root = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
	try {
		$key = $root.OpenSubKey($legacyKey)
		try { return ([string]$key.GetValue("InstallPath")).TrimEnd('\') } finally { $key.Dispose() }
	} finally {
		$root.Dispose()
	}
}

# Removes what the earlier install left: its files, its key and, when empty, its folder.
# Called with the audio service stopped, once the engine is registered under the new name.
function Remove-LegacyEngine([string]$Folder) {
	if ($Folder -and $Folder -ne $Target.TrimEnd('\')) {
		foreach ($file in $legacyFiles + $obsolete + @("config\config.txt", "config\opus.txt")) {
			$path = Join-Path $Folder $file
			if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
		}
		# anything else kept there (backups, notes) moves along with the engine
		foreach ($directory in $Folder, (Join-Path $Folder "config")) {
			$destination = if ($directory -eq $Folder) { $Target } else { Join-Path $Target "config" }
			foreach ($item in @(Get-ChildItem -LiteralPath $directory -File -Force -ErrorAction SilentlyContinue)) {
				if (-not (Test-Path -LiteralPath (Join-Path $destination $item.Name))) { Move-Item -LiteralPath $item.FullName -Destination $destination }
			}
		}
		foreach ($directory in (Join-Path $Folder "config"), $Folder) {
			if ((Test-Path -LiteralPath $directory) -and -not (Get-ChildItem -LiteralPath $directory -Force)) { Remove-Item -LiteralPath $directory -Force }
		}
		# the entry in Installed apps pointed at the uninstaller just removed; the setup writes it again
		$uninstallEntry = "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\SystemSoundEngine"
		$entry = Get-ItemProperty -LiteralPath "HKLM:\$uninstallEntry" -ErrorAction SilentlyContinue
		if ($entry -and ([string]$entry.InstallLocation).TrimEnd('\') -eq $Folder) { & reg.exe delete "HKLM\$uninstallEntry" /f /reg:64 | Out-Null }
	}
	if (Test-EngineRegistration -KeyName $legacyKey) {
		& reg.exe delete $legacyPath /f /reg:64 | Out-Null
		if ($LASTEXITCODE -ne 0) { throw "falha ao remover $legacyPath" }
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
$legacyFolder = Get-LegacyFolder
$legacy = Test-EngineRegistration -KeyName $legacyKey
if ($legacy -and -not (Test-EngineRegistration)) {
	# devices with the engine on and the effects they had before it
	& reg.exe copy $legacyPath $regPath /s /f /reg:64 | Out-Null
	if ($LASTEXITCODE -ne 0) { throw "falha ao copiar $legacyPath" }
}
if ($legacyFolder) {
	foreach ($file in "config.txt", "opus.txt") {
		$from = Join-Path $legacyFolder "config\$file"
		$to = Join-Path $Target "config\$file"
		if ((Test-Path -LiteralPath $from -PathType Leaf) -and -not (Test-Path -LiteralPath $to)) { Copy-Item -LiteralPath $from -Destination $to }
	}
}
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

# the effect now loads from the new folder; the old copy can go once nothing holds it
if ($legacy) { Invoke-WithAudioStopped { Remove-LegacyEngine $legacyFolder } }

"Motor instalado em $Target."
& "$Target\$tool" status
if ($Device.Count -gt 0) { Invoke-Tool (@("install") + $Device) }
