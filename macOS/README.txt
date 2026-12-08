System Sound para macOS

Requer macOS Sequoia 15 ou posterior. O build é universal para Apple Silicon
e Intel. A interface usa AppKit e o áudio usa Core Audio. O processamento é
estéreo e usa a saída padrão escolhida no sistema.

Para gerar o instalador em um Mac, abra o Terminal na raiz do repositório e execute

    bash macOS/package.sh

O resultado fica em macOS/build/SystemSound-macOS-universal.dmg. Abra a
imagem e arraste o System Sound para Aplicativos.

A janela do instalador (fundo com a seta, posição dos ícones e ícone do volume)
é montada pelo dmgbuild, que o package.sh instala com o pip em um ambiente
temporário. Sem internet, o .dmg sai com a janela simples do Finder.

Para compilar somente o aplicativo, execute

    bash macOS/build.sh

O script precisa de Xcode ou das ferramentas de linha de comando do Xcode
com o SDK do macOS 15 ou posterior. O resultado fica em
macOS/build/System Sound.app. O script usa assinatura ad hoc por padrão.
Para gerar uma versão de distribuição, defina OPUS_SIGN_IDENTITY com um
certificado Developer ID Application e OPUS_NOTARY_PROFILE com o perfil
do notarytool já configurado no Mac. Com uma identidade de verdade, o app
leva o hardened runtime e as permissões de SystemSound.entitlements.

No GitHub Actions, o workflow macos.yml assina e notariza sozinho quando o
repositório tem estes segredos (Settings > Secrets and variables > Actions):

    MACOS_CERT_P12        certificado Developer ID Application (.p12) em base64
    MACOS_CERT_PASSWORD   senha do .p12
    MACOS_NOTARY_KEY      chave da App Store Connect API (.p8) em base64
    MACOS_NOTARY_KEY_ID   Key ID dessa chave
    MACOS_NOTARY_ISSUER   Issuer ID da equipe

Só com os dois primeiros, o .dmg sai assinado, mas sem notarização. Sem
nenhum, o build continua com a assinatura ad hoc.

Abra System Sound, toque uma música e clique no botão Desligado, no alto
da janela, para ligar o equalizador.
Aceite a solicitação de captura de áudio do sistema. Para conceder a
permissão mais tarde, abra Ajustes do Sistema, Privacidade e Segurança,
Gravação de Tela e Áudio do Sistema. O Opus encaminha o áudio processado para
a saída padrão. Ao desligar o equalizador ou sair, o Core Audio retoma a
reprodução direta.

Fechar a janela não desliga o equalizador: o System Sound continua na
barra de menus, com o ícone das três barras. Por ele, ou pelo Dock, você
abre a janela, liga e desliga o equalizador e troca de preset. Para sair
de vez, use Encerrar o System Sound (Cmd-Q).

A janela é igual à do Windows: a linha de presets (Salvar, menu …,
pré-amplificador, Faixas ou Curva e saída), o gráfico e a tabela de
bandas com Hz, dB, Q e filtro. No modo Faixas, arraste a coluna para
cima ou para baixo; no modo Curva, arraste o ponto pela frequência e pelo
ganho (com Shift, só o ganho) e dê um clique duplo para criar uma banda.
Clique numa célula da tabela para digitar o valor; Tab passa para a
próxima. O menu … salva, renomeia, exclui, importa e exporta presets
.peace paramétricos estéreo. Presets de roteamento, multicanal e efeitos
avançados exigem conversão antes do uso. Em Configurações, cada saída de
áudio pode ter um preset automático.

Para o som não estourar, o volume geral baixa sozinho na medida do maior
reforço das bandas: com o grave em +10 dB, o resto da música desce 10 dB e o
grave fica no nível original. O pré-amplificador continua valendo por cima
disso. Picos que ainda passem do limite são arredondados por um limitador
suave, em vez de cortados.

O núcleo reutiliza o filtro biquad do Equalizer APO, de Jonas Thedering.
Os presets incluídos vêm do Peace, de Peter Verbeek. Consulte License.txt.

Validação no Mac
- Ative durante a reprodução e altere o pré-amplificador em -6 dB.
- Importe Bass Boost.peace, depois selecione Equalização plana.
- Suba o grave em +12 dB numa música com muito grave: não deve estourar.
- Troque entre alto-falantes e fones com o equalizador ligado.
- Desative o equalizador e verifique a volta da reprodução direta.
