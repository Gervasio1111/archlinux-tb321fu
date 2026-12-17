# Arch Linux ARM para o Lenovo Legion Y700 2025 (TB321FU)

Hyprland + hyprgrass, KDE Plasma, caneta Lenovo e o teclado virtual LinuxKeyboard. Ver [PLANO.md](PLANO.md).

## Estrutura

| Pasta | O que é |
|---|---|
| `pkgbuilds/linux-tb321fu` | Kernel 7.2.6 com os patches e DTS do Armada, mais o `tb321fu-boot-sync` (GRUB na partição `super`) |
| `pkgbuilds/firmware-tb321fu` | Firmware proprietário do tablet (descarregado no build, com SHA-256 fixo) |
| `pkgbuilds/linuxkeyboard` | Pacote do teclado virtual |
| `linuxkeyboard/` | Código do teclado virtual (Rust + GTK4) |
| `scripts/ci/` | Scripts de build: pacotes, `userdata`, `super.img` |
| `.github/workflows/build.yml` | Workflow do GitHub Actions |
| `rootfs-overlay/` | (opcional) ficheiros copiados por cima do sistema no fim, ex. configs do Hyprland |

## Como usar o workflow

1. Cria um repositório no GitHub com a conta que quiseres e envia para lá esta pasta. As pastas `repos/` e os `.zip` ficam de fora (`.gitignore`).
2. Em **Actions → Build TB321FU Arch Linux ARM → Run workflow**, escolhe as opções e arranca.
3. O workflow corre numa máquina ARM64 do GitHub (`ubuntu-24.04-arm`):
   - compila os pacotes num chroot Arch Linux ARM limpo e publica-os na release **`tb321fu-repo`** (repositório pacman);
   - monta o `userdata` (Arch + Hyprland + KDE + pacotes do tablet) e o `super.img` (GRUB + kernel);
   - publica tudo numa release **`tb321fu-<n.º>`**, com as instruções de flash.
4. A primeira build demora cerca de 2–4 horas. O limite do workflow é de 340 min.

O workflow usa apenas o token automático do próprio repositório (`github.token`). Não precisa de nenhuma conta configurada no PC.

## Flash

Das releases: `boot.img` (o carregador UEFI do Armada), `super.img` e `userdata.simg.part*`.

```
copy /b userdata.simg.part* userdata.simg
fastboot flash boot_a boot.img
fastboot flash super super.img
fastboot -S 700M flash userdata userdata.simg
fastboot reboot
```

Antes de apagar o Armada, guarda uma cópia das partições `boot_a` e `super`.

## Avisos

- **Repositório público vs privado:**
  - Para o tablet se atualizar com `pacman -Syu` a partir da release `tb321fu-repo`, o repositório tem de ser **público**: o pacman não se autentica no GitHub.
  - Num repositório privado, as imagens funcionam na mesma, mas os pacotes têm de ser instalados à mão.
- **Firmware proprietário:** o pacote `firmware-tb321fu` e as imagens contêm o firmware da Lenovo (como as releases do Armada). Num repositório público isso é redistribuí-lo.
- **Pacotes em falta:** se o Arch Linux ARM não tiver algum pacote da lista (por exemplo o `hyprland` para aarch64), a build não falha. O pacote é saltado e aparece em `MISSING-PACKAGES.txt` e nas notas da release.
- **Ainda não incluído:**
  - os ficheiros de suporte do tablet (UCM de áudio, regras udev, serviços `tb321fu-*`);
  - os sensores SSC;
  - o hyprgrass;
  - a config do Hyprland.

  Ver as fases 3 e 5 do plano.
