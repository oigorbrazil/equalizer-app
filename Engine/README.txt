Motor do Equalizer Opus (Windows x64)

O Equalizer Opus tem motor próprio, compilado a partir do código do
Equalizer APO incluído neste repositório (GPL v2). Ele não usa nem precisa
do Equalizer APO instalado.

Identidade do motor
  DLL          EqualizerOpusAPO.dll
  CLSIDs       {13FBB8AE-91B1-4C11-9A92-2D95A332E2C1} (pre-mix)
               {B16FEFFD-E3DF-4154-8F25-1935A242D1C9} (post-mix)
  Registro     HKLM\SOFTWARE\EqualizerOpus (InstallPath, ConfigPath)
  Pasta        C:\Program Files\EqualizerOpus
  Configuração config\config.txt, que inclui config\opus.txt
               (o arquivo que a interface grava)

O Equalizer APO original e o Opus não podem estar no mesmo dispositivo. O
OpusDevice.exe recusa a instalação (código 3) quando encontra o APO
original no dispositivo.

Compilar
  Requer Visual Studio Build Tools 2022 com o SDK do Windows 10.0.26100.
  1. Extraia em %LOCALAPPDATA%\opus-engine-deps os arquivos oficiais:
       sndfile\   libsndfile-1.2.2-win64.zip
       fftw\      fftw-3.3.5-dll64.zip
       muparserx\ código-fonte do muparserx v4.0.12
  2. powershell -File Engine\Prepare-Deps.ps1
  3. powershell -File Engine\Build-Engine.ps1
  O resultado fica em x64\Release.

Instalar (PowerShell como administrador)
  Engine\Install-OpusEngine.ps1 -Device default
  Para escolher os dispositivos depois, use Configurações > Dispositivo
  na interface ou OpusDevice.exe list / install / uninstall.

Remover
  Engine\Install-OpusEngine.ps1 -Uninstall
