# System Sound

Equalizador do sistema para Windows e macOS.

- **Windows:** motor de áudio próprio (APO em `Engine/`), sem depender do Equalizer APO ou do Peace. A interface nativa (C++, Direct2D) fica em `App/` e o instalador em `Setup/`; compile com `App/Build-App.ps1`.
- **macOS:** app nativo (AppKit + Core Audio) em `macOS/`, com a mesma interface do Windows.

Os perfis ficam em `Documentos/System Sound`, e o app inicia junto com o sistema.

## Compilar

- Motor: `Engine/Build-Engine.ps1` (veja `Engine/README.txt`).
- App e instalador do Windows: `Setup/Build-SystemSoundInstaller.ps1`.
- macOS: `macOS/build.sh` e `macOS/package.sh` (requer macOS 15).

## Licença

GPL — veja `License.txt`.
