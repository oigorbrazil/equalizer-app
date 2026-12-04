# Prepares the third-party libraries for the Equalizer Opus engine (x64).
# Expects the official archives already extracted in -Root:
#   sndfile\libsndfile-1.2.2-win64, fftw (fftw-3.3.5-dll64), muparserx\muparserx-4.0.12
# Produces -Root\x64\{include,lib,bin}.
param([string]$Root = "$env:LOCALAPPDATA\opus-engine-deps")
$ErrorActionPreference = "Stop"

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -property installationPath
$vcvars = "$vs\VC\Auxiliary\Build\vcvarsall.bat"

$out = "$Root\x64"
New-Item -ItemType Directory -Force "$out\include", "$out\lib", "$out\bin", "$Root\build\muparserx" | Out-Null

# libsndfile: prebuilt
$snd = Get-ChildItem "$Root\sndfile" -Directory | Select-Object -First 1
Copy-Item "$($snd.FullName)\include\*" "$out\include" -Force
Copy-Item "$($snd.FullName)\lib\sndfile.lib" "$out\lib" -Force
Copy-Item "$($snd.FullName)\bin\sndfile.dll" "$out\bin" -Force

# FFTW: prebuilt DLL, import library generated from the .def
Copy-Item "$Root\fftw\fftw3.h" "$out\include" -Force
Copy-Item "$Root\fftw\libfftw3f-3.dll" "$out\bin\fftw3f.dll" -Force
$def = Get-Content "$Root\fftw\libfftw3f-3.def"
$def = $def | ForEach-Object { if ($_ -match '^LIBRARY') { 'LIBRARY fftw3f.dll' } else { $_ } }
if (-not ($def -match '^LIBRARY')) { $def = @('LIBRARY fftw3f.dll') + $def }
Set-Content "$Root\build\fftw3f.def" $def -Encoding ascii

# muparserx: static library built from source
$mpx = Get-ChildItem "$Root\muparserx" -Directory | Select-Object -First 1
Copy-Item "$($mpx.FullName)\parser\*.h" "$out\include" -Force
# Equalizer APO code uses the wide-string build of muparserx (as in v3.0.1)
$h = "$out\include\mpDefines.h"; $t = Get-Content $h -Raw
if ($t -notmatch 'define MUP_USE_WIDE_STRING') { Set-Content $h ("#ifndef MUP_USE_WIDE_STRING`r`n#define MUP_USE_WIDE_STRING`r`n#endif`r`n" + $t) -NoNewline }

# muparserx 4.0.12 has a typo in its wide-string branch (swscan_s)
$fs = "$($mpx.FullName)\parser\mpFuncStr.cpp"; (Get-Content $fs -Raw).Replace('swscan_s', 'swscanf_s') | Set-Content $fs -NoNewline

$cmd = @"
call "$vcvars" x64 >nul
lib /nologo /machine:x64 /def:"$Root\build\fftw3f.def" /out:"$out\lib\fftw3f.lib" || exit /b 1
cd /d "$Root\build\muparserx"
del /q *.obj 2>nul
cl /nologo /c /O2 /MD /EHsc /std:c++17 /DNDEBUG /DMUP_USE_WIDE_STRING /D_UNICODE /DUNICODE /D_CRT_SECURE_NO_WARNINGS /I"$out\include" "$($mpx.FullName)\parser\*.cpp" || exit /b 1
lib /nologo /out:"$out\lib\muparserx.lib" *.obj || exit /b 1
"@
$bat = "$Root\build\prepare.cmd"
Set-Content $bat $cmd -Encoding ascii
$env:PATH = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer;$env:PATH"
$ErrorActionPreference = "Continue"
cmd /c "`"$bat`"" 2>&1 | Select-Object -Last 5
if ($LASTEXITCODE -ne 0) { throw "falha ao preparar bibliotecas ($LASTEXITCODE)" }
Get-ChildItem "$out\lib", "$out\bin" | Select-Object Name, Length





