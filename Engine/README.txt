Motor do System Sound (Windows x64)

O System Sound tem motor próprio, escrito do zero na pasta OpusEngine\.
Ele não usa nem precisa do Equalizer APO, do Peace ou de bibliotecas
externas (sndfile, fftw, muparserx ou o runtime do Visual C++).

O que o motor lê
  config\config.txt, que inclui config\opus.txt (o arquivo que a interface grava).
  Comandos entendidos: Include, Device, Channel, Preamp e Filter.
  Tipos de filtro: PK/PEQ/Modal, LP/LPQ, HP/HPQ, BP, LS/LSC, HS/HSC, NO e AP,
  com Q, inclinação (dB) ou largura em oitavas (BW Oct).
  Os demais comandos são ignorados. O arquivo é relido assim que é salvo, com
  uma transição de 10 ms entre o som antigo e o novo.

Arquivos
  OpusEngine\OpusDsp.*        projeto e processamento dos filtros (biquads)
  OpusEngine\OpusConfig.*     leitura de config.txt / opus.txt
  OpusEngine\OpusProcessor.*  aplica o plano de filtros por canal
  OpusEngine\Windows\OpusApo.cpp     efeito de áudio carregado pelo Windows
  OpusEngine\Windows\OpusDevice.cpp  liga e desliga o efeito nos dispositivos
  OpusEngine\Tests\EngineTests.cpp   testes do núcleo (também usados no Mac)

Identidade do motor
  DLL          EqualizerOpusAPO.dll
  CLSIDs       {13FBB8AE-91B1-4C11-9A92-2D95A332E2C1} (pre-mix)
               {B16FEFFD-E3DF-4154-8F25-1935A242D1C9} (post-mix)
  Registro     HKLM\SOFTWARE\EqualizerOpus (InstallPath, ConfigPath)
               HKLM\SOFTWARE\EqualizerOpus\Child APOs\{dispositivo}
  Pasta        C:\Program Files\EqualizerOpus

O Equalizer APO original e o System Sound não podem estar no mesmo
dispositivo. O OpusDevice.exe recusa a instalação (código 3) quando encontra
o APO original no dispositivo.

Compilar
  Requer Visual Studio Build Tools 2022 com o SDK do Windows 10.
  powershell -File Engine\Build-Engine.ps1
  Compila e roda os testes; o resultado fica em x64\Release.

Instalar (PowerShell como administrador)
  Engine\Install-OpusEngine.ps1 -Device default
  Para escolher os dispositivos depois, use Configurações > Dispositivo
  na interface ou OpusDevice.exe list / install / uninstall.

Remover
  Engine\Install-OpusEngine.ps1 -Uninstall
