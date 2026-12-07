param(
    [Parameter(Mandatory)][string]$Setup,
    [switch]$DefaultDevice
)

$ErrorActionPreference = 'Stop'
$engineArguments = @('/S')
if ($DefaultDevice) { $engineArguments += '/DEFAULTDEVICE' }
try {
    $engine = Start-Process -FilePath $Setup -ArgumentList $engineArguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    exit $engine.ExitCode
} catch {
    if ($_.Exception -is [System.ComponentModel.Win32Exception]) { exit $_.Exception.NativeErrorCode }
    Write-Error $_ -ErrorAction Continue
    exit 1
}
