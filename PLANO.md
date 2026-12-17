# Plano: Arch Linux ARM + Hyprland + hyprgrass para o Lenovo Legion Y700 2025 (TB321FU)

Data: 17/12/2026. Baseado nos dois repos em `repos/` (extraídos dos zips) e no handoff.

## 0. O que os repos trazem (resumo da análise)

### `ArchLinuxARM-Y700-TB321FU-main` (esqueleto de build Arch)
- Workflow GitHub Actions que gera duas imagens:
  - **rootfs ext4** a partir do tarball oficial `ArchLinuxARM-aarch64-latest` (pacman, keyring, utilizador `alarm`, locale, sudo);
  - **imagem FAT de arranque** com GRUB (`BOOTAA64.EFI` + `QCOMRAMP.EFI`), `Image`, DTB e `grub.cfg`.
- **Não traz kernel, DTS nem firmware próprios.** Vai buscá-los às releases do GUF296 (kernel **7.1.1**, firmware em `.deb`, modelo de GRUB de 2026-06-25).
- Arranca **sem initramfs** e tem predefinições chinesas (`Asia/Shanghai`, `zh_CN.UTF-8`, root/root, sudo sem password).
- Serve como **ponto de partida para o pipeline**. As peças do dispositivo devem vir do Armada, que é mais recente.

### `armada-tb321fu-main` (fonte das peças do dispositivo)
- **Kernel 7.2.6** com 389 patches (`packages/kernel/patches/series`) e o overlay de config `config/armada-kernel.config.overrides`. Script de build em `packages/kernel/scripts/build-kernel.sh`.
- **Device tree:** `packages/kernel/dts/sm8650-lenovo-tb321fu.dts` (painel BOE) e `sm8650-lenovo-tb321fu-csot.dts` (painel CSOT).
- **Firmware proprietário:** fica fora do repo, em `enij90/firmware-lenovo-tb321fu` v2026.10.15, com SHA-256 fixo (`build_files/tb321fu-firmware.env`). Inclui ADSP/CDSP, GPU zap, VPU, firmware de toque, amplificador, Wi-Fi e a config do Sensor Core.
- **Caneta: já suportada no kernel.** O driver Novatek NT36523 SPI (patch `0806`, `CONFIG_TOUCHSCREEN_NT36523_SPI=m`) cria um segundo dispositivo, **`NVTCapacitivePen`**, com pressão, inclinação X/Y, distância (hover) e 2 botões (`BTN_STYLUS`, `BTN_STYLUS2`). O DTS ativa-o com `novatek,pen-support`, e o driver liga-o por omissão.
- **Rotação do toque e da caneta:** `system_files/usr/lib/udev/rules.d/90-lenovo-tb321fu-touch.rules` (matriz libinput, porque o painel é retrato nativo e a sessão corre em paisagem).
- **Áudio:** UCM em `system_files/usr/share/alsa/ucm2/.../TB321FU` + config do WirePlumber.
- **Sensores (giroscópio, acelerómetro, luz):** libssc + hexagonrpc + iio-sensor-proxy com SSC (`packages/tb321fu-sensors`). **O handoff está desatualizado:** segundo o README atual, sensores, rotação e câmaras já funcionam.
- **Serviços do dispositivo:** `tb321fu-*` (USB host/OTG, limite de carga, RTC, GPU PM, marcar arranque OK, BT).
- **Mesa 26.3.1** com patches Turnip/Freedreno, quase todos para jogos.
- **Cadeia de arranque (a manter igual):** partição `boot_a` = carregador UEFI do GUF296, partição `super` = FAT de 256 MiB com GRUB + `Image` + initrd + DTBs, partição `userdata` = rootfs.

## 1. Decisões de arquitetura

| Tema | Decisão | Porquê |
|---|---|---|
| Base | Arch Linux ARM (mutável, pacman) | Com compiladores e headers no próprio sistema, o hyprgrass compila-se no tablet. Era o grande problema no Armada/bootc. |
| Pipeline | Fork do repo ALARM, com as fontes trocadas para as do Armada | O pipeline já funciona. Só mudam o kernel, o firmware e os ficheiros do sistema. |
| Kernel | PKGBUILD próprio `linux-tb321fu` a partir de `packages/kernel` do Armada (7.2.6 + patches + overrides) | Mais recente que o 7.1.1 do GUF296, com caneta, 165 Hz, CSOT, carga e USB. Como pacote pacman, atualiza-se com `pacman -Syu` a partir de um repo próprio. |
| Initramfs | Usar `mkinitcpio` (o Armada usa dracut) | O toque e outros drivers são módulos, e o firmware tem de estar disponível cedo. É também mais robusto do que arrancar sem initrd. |
| Partições | As mesmas do Armada: `boot_a`, `super` (FAT/GRUB), `userdata` (rootfs) | Mudar entre Armada e Arch passa a ser só reflashar `super` e `userdata`. O LMSA continua a servir para voltar ao Android. |
| Sessões | **Hyprland** por omissão + **KDE Plasma** como segunda sessão, escolhidas no SDDM | O handoff pede as duas. |
| Plugins | `hyprpm` (ou PKGBUILD do hyprgrass) + versão do Hyprland fixada | Evita que um `pacman -Syu` parta o plugin. |

## 2. Fases

### Fase 1: Repositório e CI
1. Criar um repo (fork do `ArchLinuxARM-Y700-TB321FU`) com esta estrutura:
   ```
   pkgbuilds/linux-tb321fu/        # kernel + DTBs + headers
   pkgbuilds/firmware-tb321fu/     # firmware enij90 com SHA fixo
   pkgbuilds/tb321fu-support/      # udev, UCM, wireplumber, serviços tb321fu-*, scripts
   pkgbuilds/tb321fu-sensors/      # libssc, hexagonrpc, iio-sensor-proxy-ssc, als-bridge
   pkgbuilds/hyprgrass/            # opcional, ver fase 5
   pkgbuilds/linux-keyboard/       # o teclado virtual, ver fase 6
   overlay/                        # configs de Hyprland, SDDM, etc. (OVERLAY_DIR)
   scripts/ci/                     # vindos do repo ALARM
   ```
2. Um runner **ARM64 nativo** (GitHub `ubuntu-24.04-arm`) evita qemu no chroot e na compilação do kernel. O chroot do rootfs aarch64 precisa disto ou de `qemu-user-static` + binfmt.
3. Job 1 compila os pacotes (`makepkg` num contentor `archlinuxarm`) e publica-os como **repo pacman próprio**, por exemplo `[tb321fu]` em GitHub Releases ou Pages, assinado com GPG.
4. Job 2 corre `build-rootfs-image.sh`, com o repo `[tb321fu]` no `pacman.conf` e `PACKAGE_LIST` a incluir os pacotes do dispositivo e do ambiente gráfico.
5. Job 3 corre `build-grub-image.sh`, com o `Image` e os DTBs do pacote `linux-tb321fu` e o initrd do mkinitcpio, e gera o `super.img`.
6. Mudar as predefinições: `TZ_REGION=Europe/Lisbon`, `LANG_NAME=pt_PT.UTF-8`, sudo **com** password, root bloqueado.

### Fase 2: Kernel `linux-tb321fu`
1. O PKGBUILD descarrega o tarball do kernel 7.2.6 e aplica `packages/kernel/patches/series` pela ordem certa. Os DTS `sm8650-lenovo-tb321fu*.dts` vão para `arch/arm64/boot/dts/qcom/`.
2. A config parte de `defconfig` + `armada-kernel.config.overrides`, como faz `build-kernel.sh`. Ler esse script e reproduzir os passos dele.
3. Garantir **built-in (=y)**: UFS, painel, DRM/MSM, `CONFIG_EFI`, btrfs/ext4. Isto já está nos overrides ("everything it depends on is forced =y").
4. Para o Hyprland, acrescentar se faltar: `CONFIG_INPUT_UINPUT`, `CONFIG_HID_MULTITOUCH`, `CONFIG_DRM_MSM` com DPU e atomic.
5. Pacotes gerados: `linux-tb321fu` (Image, módulos, DTBs em `/boot/dtbs/qcom/`) e `linux-tb321fu-headers` (para DKMS ou módulos externos).
6. Hook pacman que, a cada atualização do kernel, copia `Image`, `initramfs-linux-tb321fu.img` e os DTBs para a FAT `super` e regenera o `grub.cfg`. É o equivalente ao `tb321fu-grub-sync` do Armada. Manter também uma entrada **"(previous)"** com o kernel anterior.

### Fase 3: Firmware e suporte do dispositivo
1. `firmware-tb321fu`: descarrega `firmware-lenovo-tb321fu-2026.10.15.tar.gz` e verifica o SHA-256 `951b797a…7ea7f`. Instala `usr/lib/firmware` e `usr/share/qcom`. Inclui `novatek_ts_boe_fw.bin` (toque) e a variante CSOT.
2. Também é preciso o pacote Arch `linux-firmware-qcom` (Wi-Fi ath12k, Bluetooth) e `linux-firmware-realtek` (r8152, para docks USB).
3. `tb321fu-support`: portar de `system_files/`:
   - udev: `90-lenovo-tb321fu-touch.rules`, `80-tb321fu-sensors.rules`, `91-*-usb-host.rules`, `91-*-charging-speed.rules`;
   - UCM `alsa/ucm2/.../sm8650/TB321FU` e config do WirePlumber;
   - serviços `tb321fu-usb`, `tb321fu-usb-host`, `tb321fu-rtc`, `tb321fu-charge-limit`, `tb321fu-gpu-pm`, `tb321fu-mark-boot-successful`, `tb321fu-bt-discovery-kick`, com os scripts em `usr/libexec/tb321fu/`;
   - `tb321fu-panel` adaptado: escolhe o DTB BOE ou CSOT no `grub.cfg`.
   - Rever cada script e retirar o que dependa de ostree/bootc ou do Steam (`steamos-manager`, `armada-*`).
4. `tb321fu-sensors`: converter os `.spec` de `packages/tb321fu-sensors/specs` em PKGBUILDs (libssc, hexagonrpc, iio-sensor-proxy com SSC, tb321fu-als-bridge), com os mesmos patches.
5. Mesa: começar pelo `mesa` / `vulkan-freedreno` do ALARM. Os patches do Armada são para jogos. Passar a um `mesa-tb321fu` só se houver problemas no Adreno 750.

### Fase 4: Primeiro arranque (sem ambiente gráfico)
1. Imagem mínima: base + kernel + firmware + suporte + `networkmanager` + `openssh` (ativo).
2. Flash a partir do Armada atual ou do Android desbloqueado:
   ```
   fastboot flash super super.img
   fastboot -S 700M flash userdata userdata.simg
   ```
   O `boot_a` (carregador UEFI) é o mesmo do Armada: reutilizar o `boot.img` da release do Armada.
3. Checklist pelo SSH:
   - [ ] o ecrã liga (testar as entradas BOE/CSOT);
   - [ ] `libinput list-devices` mostra `NVTCapacitiveTouchScreen` **e** `NVTCapacitivePen`;
   - [ ] Wi-Fi, Bluetooth, áudio (`aplay -l`, UCM), carga, USB-C;
   - [ ] `vulkaninfo` mostra Turnip e `eglinfo` mostra Freedreno;
   - [ ] `monitor-sensor` mostra a orientação (sensores SSC).
4. Antes de apagar o Armada, guardar uma cópia das partições `super` e `boot_a` (`dd` por SSH).

### Fase 5: Hyprland + hyprgrass
1. Pacotes: `hyprland`, `xdg-desktop-portal-hyprland`, `hyprpolkitagent`, `waybar`, `kitty`, `fuzzel` ou `wofi`, `mako`, `hyprlock`, `hypridle`, `hyprpaper`, `pipewire`/`wireplumber`, `sddm`.
   - **A verificar:** se o ALARM tem `hyprland` atualizado para aarch64. Se não tiver, compilar no CI como mais um PKGBUILD (com `hyprutils`, `aquamarine`, `hyprlang`, `hyprgraphics`, `hyprcursor`).
2. **hyprgrass**, duas opções:
   - **A (recomendada para começar):** no tablet, `hyprpm add https://github.com/horriblename/hyprgrass` e `hyprpm enable hyprgrass`, com `exec-once = hyprpm reload -n` no config. Funciona porque o Arch tem `base-devel`, `cmake`, `meson` e os headers do Hyprland.
   - **B (para a imagem):** PKGBUILD `hyprgrass` no repo `[tb321fu]`, compilado contra a mesma versão do `hyprland`, com dependência exata (`depends=('hyprland=X.Y.Z')`).
   - Nas duas: `IgnorePkg = hyprland` no `pacman.conf`, ou atualizar sempre os dois juntos. Um hook pacman `PostTransaction` corre `hyprpm update` quando o `hyprland` muda.
3. Config base (`overlay/etc/skel/.config/hypr/hyprland.conf`):
   ```ini
   monitor = DSI-1, 2560x1600@165, 0x0, 1.6, transform, 1   # paisagem; confirmar nome e transform
   input {
     touchdevice { transform = 1; output = DSI-1 }
     tablet      { transform = 1; output = DSI-1 }          # caneta
   }
   plugin:touch_gestures {
     sensitivity = 4.0
     workspace_swipe_fingers = 3
     long_press_delay = 400
     edge_margin = 10
     hyprgrass-bind  = , edge:r:l, workspace, +1
     hyprgrass-bind  = , edge:l:r, workspace, -1
     hyprgrass-bind  = , edge:d:u, exec, <toggle do teclado virtual>
     hyprgrass-bind  = , swipe:4:d, killactive
     hyprgrass-bindm = , longpress:2, movewindow
     hyprgrass-bindm = , longpress:3, resizewindow
   }
   gestures { workspace_swipe_touch = true }
   ```
   **Atenção à rotação em dobro:** a regra udev do Armada já aplica uma matriz de calibração ao toque e à caneta. Usar **só uma** das duas: a matriz udev **ou** o `transform` do Hyprland. A proposta é retirar a regra udev e controlar tudo pelo Hyprland, que também acompanha a rotação automática.
4. **Rotação automática:** com os sensores SSC a funcionar, `iio-hyprland` (ou um script sobre `monitor-sensor`) roda o monitor, o toque e a caneta em conjunto.
5. SDDM com sessões `hyprland.desktop` e `plasma.desktop`. Autologin para Hyprland é opcional. Instalar o tema/teclado do SDDM com suporte a toque, porque no ecrã de login não há teclado físico.
6. KDE: `plasma-meta` (ou `plasma-desktop` mínimo) + `maliit-keyboard` para o KDE. O Armada usa kwin e powerdevil com patches. Testar se as versões do Arch servem (rotação, VRR, 165 Hz).

### Fase 6: Caneta Lenovo
O kernel já faz a parte difícil (fase 2). Falta isto:
1. Confirmar o modelo da caneta. A do Y700 2025 é a Lenovo Legion Pen / Tab Pen Plus, protocolo Novatek. O DTS **não** tem `novatek,wgp-stylus`: se as coordenadas da caneta saírem ao dobro ou a metade, é essa propriedade que falta.
2. Teste: `libinput debug-events --device /dev/input/eventX` com pressão, tilt, hover e os 2 botões.
3. No Hyprland, o dispositivo aparece como tablet. Configurar `input:tablet` (output, transform, `relative_input = false`) e, se necessário, um bloco `device { name = nvtcapacitivepen ... }`.
4. Mapear os botões da caneta (`BTN_STYLUS` = clique direito, `BTN_STYLUS2` = borracha ou ação) no Hyprland ou nas apps.
5. Apps para testar: **Xournal++**, **Rnote**, **Krita** (pressão e tilt).
6. O driver lê a **bateria da caneta** (`pen_battery`) mas não a expõe. Melhoria opcional: um patch que a exponha como `power_supply`.
7. Rejeição da palma: confirmar que o toque é ignorado enquanto a caneta está em hover (o firmware Novatek costuma fazê-lo). Se não, tratar no driver ou com `hyprgrass`/libinput.

### Fase 7: Teclado virtual (LinuxKeyboard)
Código em `linuxkeyboard/` neste repo: Rust + GTK4 + gtk4-layer-shell. Pacote em `pkgbuilds/linuxkeyboard`.

Já feito: os rótulos acompanham o layout do sistema (keymap XKB do compositor, `src/xkb.rs`), e voltar a correr `linuxkeyboard` mostra ou esconde o teclado (pontos 1 e 2 abaixo).

O que já faz e serve para o tablet:
- Janela layer-shell na camada Overlay, **sem roubar o foco**. Pode mover-se e mudar de tamanho, e tem opacidade e temas.
- As teclas saem por **`/dev/uinput`**, por isso funciona em qualquer app, também no Hyprland. Precisa da regra udev `uaccess` (o `install.sh` cria-a) e de `CONFIG_INPUT_UINPUT=y`, que já está no kernel.
- **Mostrar e esconder sozinho:** tenta primeiro `zwp_input_method_v2` (é este que o Hyprland oferece) e depois `zwp_input_method_v1` (KWin). No Hyprland deve aparecer sozinho quando se toca num campo de texto. O README diz que não, mas o código (`src/ime.rs`) já suporta. Falta testar.
- Tem ícone na bandeja (SNI): o waybar mostra-o, e um clique mostra ou esconde.
- Tem também um **touchpad virtual** (rato relativo, scroll, cliques), útil num tablet.
- Layouts PT embutidos: completo, compacto, com touchpad e numpad.

O que falta para o integrar:
1. **Toggle por comando.** Hoje só há a bandeja e a deteção de campo de texto. Para um gesto do hyprgrass (por exemplo deslizar do fundo para cima) é preciso que voltar a correr `linuxkeyboard` mostre ou esconda o teclado. A app já é uma `gtk4::Application` com instância única, e o segundo `activate` chega à instância que já está a correr, mas hoje é ignorado (`main.rs`). Mudança pequena.
2. **PKGBUILD `linuxkeyboard`** com `cargo build --release --locked` e dependências `gtk4` e `gtk4-layer-shell`. Instala o binário, o `.desktop` (com `X-KDE-Wayland-VirtualKeyboard=true` para o KDE) e a regra udev do uinput. O código-fonte tem de estar num sítio a que o CI chegue: um repo git (GitHub) ou uma cópia em `pkgbuilds/linuxkeyboard/`.
3. **Hyprland:** `exec-once = linuxkeyboard` e `input:kb_layout = pt`, porque os rótulos são visuais e o carácter que sai depende do layout do sistema. Mais o bind do hyprgrass para o toggle.
4. **Rotação:** a posição é guardada em `x,y` com âncora no canto superior esquerdo. Ao rodar o ecrã pode ficar fora do ecrã (há um `clamp_to_monitor`, mas é preciso testar).
5. **Toque com vários dedos:** confirmar que escrever depressa com dois dedos não perde teclas, porque cada tecla é um `GestureClick` do GTK.
6. **Conflito de IME:** só um cliente pode usar o `input_method_v2`. Não instalar fcitx5/ibus em modo Wayland ao mesmo tempo.
7. **KDE:** escolher o LinuxKeyboard em Definições → Teclado → Teclado virtual. O maliit deixa de ser preciso.

### Fase 8: Polimento e manutenção
- Atualizações: `pacman -Syu` a partir do ALARM + `[tb321fu]`. Acompanhar o repo do Armada (novos patches de kernel e firmware) e reconstruir `linux-tb321fu`.
- Recuperação: entrada GRUB "(previous)", SSH sempre ativo, `snapper`/btrfs opcional no `userdata` (o Armada usa btrfs, o ALARM ext4). Btrfs + snapshots dá uma reversão parecida com a do bootc.
- Energia: `power-profiles-daemon`, limite de carga (serviço `tb321fu-charge-limit`), testar suspensão (os patches de suspensão do Armada estão no kernel).

## 3. Riscos e perguntas em aberto
- **Hyprland no ALARM:** existe e está atualizado para aarch64? Se não, é preciso compilar a família hypr* toda.
- **Versão hyprgrass ↔ Hyprland:** o hyprgrass segue o Hyprland git ou as versões estáveis. Escolher uma tag compatível e fixá-la.
- **Arrancar com initramfs:** o repo ALARM arranca sem ele. Confirmar que o GRUB do GUF296 (`QCOMRAMP.EFI` com `linuxdirect`) aceita `initrd`. O Armada usa `initrd` no `grub.cfg` (`grub-sync`), por isso deve aceitar.
- **Scripts `tb321fu-*`** escritos para Fedora/ostree: rever um a um.
- **Licenças:** o firmware é proprietário. Não o pôr num repo público: descarregá-lo no build, como faz o Armada.
- **CSOT vs BOE:** saber qual é o painel do teu tablet (`adb shell getprop ro.vendor.display.paneltype`, `1` = BOE) ou usar o `tb321fu-panel` atual no Armada.
- **Teclado virtual:** falta testar se o LinuxKeyboard aparece sozinho no Hyprland (via `input_method_v2`) e acrescentar-lhe um toggle por comando para o gesto do hyprgrass.

## 4. Ordem sugerida
1. Fase 1 + 2 (CI + kernel compilado) → 2. Fase 3 + 4 (arranque mínimo com SSH) → 3. Fase 5 (Hyprland + hyprgrass) → 4. Fase 6 (caneta) → 5. Fase 7 (teclado) → 6. KDE e polimento.

Até à fase 4 estar a funcionar, o Armada fica no tablet como sistema de reserva (cópia de `super`/`boot_a` guardada).
