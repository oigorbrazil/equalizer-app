# Installs or removes the Equalizer Opus engine. Run as administrator.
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

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw "Execute este script como administrador." }

function Invoke-Tool([string[]]$Arguments) {
	& "$Target\$tool" @Arguments
	if ($LASTEXITCODE -ne 0) { throw "$tool $($Arguments -join ' ') terminou com codigo $LASTEXITCODE" }
}

if ($Uninstall) {
	if (Test-Path "$Target\$tool") { Invoke-Tool @("uninstall", "all") }
	if (Test-Path "$Target\$dll") { Start-Process regsvr32.exe -ArgumentList "/u /s `"$Target\$dll`"" -Wait }
	& reg.exe delete "HKLM\SOFTWARE\EqualizerOpus" /f /reg:64 2>$null | Out-Null
	# the audio engine may still hold the DLL until the service restarts
	Restart-Service AudioSrv -Force -ErrorAction SilentlyContinue
	Get-ChildItem $Target -Exclude config -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
	"Motor removido. A pasta $Target\config foi mantida com suas configuracoes."
	return
}

$files = @($dll, $tool, "sndfile.dll", "fftw3f.dll", "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")
foreach ($f in $files) { if (-not (Test-Path "$Source\$f")) { throw "Arquivo ausente em ${Source}: $f (rode Engine\Build-Engine.ps1)" } }

New-Item -ItemType Directory -Force "$Target\config" | Out-Null
if (Test-Path "$Target\$dll") {
	# replacing a loaded engine: release it first
	Restart-Service AudioSrv -Force
}
foreach ($f in $files) { Copy-Item "$Source\$f" "$Target\$f" -Force }

$config = "$Target\config\config.txt"
if (-not (Test-Path $config)) {
	Set-Content $config "Include: opus.txt" -Encoding utf8
}
if (-not (Test-Path "$Target\config\opus.txt")) { Set-Content "$Target\config\opus.txt" "Preamp: 0 dB" -Encoding utf8 }
# the interface runs without elevation and writes its filters here
& icacls.exe "$Target\config" /grant "*S-1-5-32-545:(OI)(CI)M" /T /Q | Out-Null

# reg.exe: the PowerShell registry provider is refused here on some systems
$regPath = "HKLM\SOFTWARE\EqualizerOpus"
foreach ($v in @(@("InstallPath", $Target), @("ConfigPath", "$Target\config"), @("EnableTrace", "false"))) {
	& reg.exe add $regPath /v $v[0] /t REG_SZ /d $v[1] /f /reg:64 | Out-Null
	if ($LASTEXITCODE -ne 0) { throw "falha ao gravar $regPath\$($v[0])" }
}

$p = Start-Process regsvr32.exe -ArgumentList "/s `"$Target\$dll`"" -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "regsvr32 falhou ($($p.ExitCode))" }

"Motor instalado em $Target."
& "$Target\$tool" status
if ($Device.Count -gt 0) { Invoke-Tool (@("install") + $Device) }
