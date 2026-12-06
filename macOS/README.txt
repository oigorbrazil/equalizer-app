Equalizer App para macOS

Requer macOS Sequoia 15 ou posterior. O build é universal para Apple Silicon
e Intel. A interface usa AppKit e o áudio usa Core Audio. O processamento é
estéreo e usa a saída padrão escolhida no sistema.

Para gerar o instalador em um Mac, abra o Terminal na raiz do repositório e execute

    bash macOS/package.sh

O resultado fica em macOS/build/EqualizerApp-macOS-universal.dmg. Abra a
imagem e arraste o Equalizer App para Aplicativos.

Para compilar somente o aplicativo, execute

    bash macOS/build.sh

O script precisa de Xcode ou das ferramentas de linha de comando do Xcode
com o SDK do macOS 15 ou posterior. O resultado fica em
macOS/build/Equalizer App.app. O script usa assinatura ad hoc por padrão.
Para gerar uma versão de distribuição, defina OPUS_SIGN_IDENTITY com um
certificado Developer ID Application e OPUS_NOTARY_PROFILE com o perfil
do notarytool já configurado no Mac.

Abra Equalizer App, toque uma música e clique em Ativar equalizador.
Aceite a solicitação de captura de áudio do sistema. Para conceder a
permissão mais tarde, abra Ajustes do Sistema, Privacidade e Segurança,
Gravação de Tela e Áudio do Sistema. O Opus encaminha o áudio processado para
a saída padrão. Ao desligar o equalizador ou sair, o Core Audio retoma a
reprodução direta.

A tela inicial tem 13 bandas e pré-amplificador. Os botões Importar e
Salvar leem e gravam presets .peace paramétricos estéreo. Presets de
roteamento, multicanal e efeitos avançados exigem conversão antes do uso.
O núcleo reutiliza o filtro biquad do Equalizer APO, de Jonas Thedering.
Os presets incluídos vêm do Peace, de Peter Verbeek. Consulte License.txt.

Validação no Mac
- Ative durante a reprodução e altere o pré-amplificador em -6 dB.
- Importe Bass Boost.peace, depois selecione Equalização plana.
- Troque entre alto-falantes e fones com o equalizador ligado.
- Desative o equalizador e verifique a volta da reprodução direta.
