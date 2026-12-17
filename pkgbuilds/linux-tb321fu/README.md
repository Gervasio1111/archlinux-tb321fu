# linux-tb321fu

Kernel do Arch Linux ARM para o Lenovo Legion Y700 2025 (TB321FU): Linux 7.2.6 com a série de patches, a config e os device trees do [armada-tb321fu](https://github.com/enij90/armada-tb321fu).

## Ficheiros

| Ficheiro | O que é |
|---|---|
| `PKGBUILD` | Gera `linux-tb321fu` (Image, módulos, DTBs BOE e CSOT) e `linux-tb321fu-headers` |
| `armada-kernel-src.tar.gz` | Patches + `series` + `armada-kernel.config.overrides` + DTS do TB321FU, tirados do repo Armada |
| `sync-from-armada.sh` | Volta a gerar o tarball a partir de um checkout novo do Armada e atualiza `pkgver` e o checksum |
| `config.local` | Opções extra para Arch, mkinitcpio e Hyprland, aplicadas depois das do Armada |
| `tb321fu-boot-sync` | Copia o kernel, o initramfs e os DTBs para a FAT do GRUB (partição `super`) e escreve o `grub.cfg` |
| `tb321fu-boot.conf` | `/etc/tb321fu/boot.conf`: root, argumentos do kernel, painel (BOE/CSOT) |
| `95-tb321fu-boot-sync.hook` | Hook do pacman: corre o `tb321fu-boot-sync` depois do mkinitcpio |

## Compilar

Em aarch64 nativo (runner GitHub `ubuntu-24.04-arm` com um contentor Arch Linux ARM, ou no próprio tablet):

```bash
gpg --recv-keys ABAF11C65A2970B130ABE3C479BE3E4300411886 647F28654894E3BD457199BE38DBBDC86092693E   # Linus, Greg KH (opcional)
makepkg -s
```

O `prepare()` falha logo se algum patch não entrar limpo, ou se uma opção pedida como `=y` acabar como módulo ou desligada. São as mesmas regras do `build-kernel.sh` do Armada.

Só compila os dois DTBs do TB321FU, não os das outras consolas do Armada.

## Arranque

O tablet arranca assim: ABL → carregador UEFI do GUF296 (`boot_a`) → GRUB na FAT no início da partição `super` → `Image` + initrd + DTB. O GRUB só arranca o que estiver nessa FAT, por isso:

1. o pacote instala `/usr/lib/modules/<kver>/vmlinuz` e o hook do mkinitcpio cria `/boot/vmlinuz-linux-tb321fu` e `/boot/initramfs-linux-tb321fu.img`;
2. o `tb321fu-boot-sync` copia esses ficheiros e os DTBs para a FAT, num de dois slots (`a`/`b`). O slot antigo fica como entrada **"(previous)"** no GRUB;
3. o `grub.cfg` tem uma entrada para o painel de `boot.conf` e outra para o outro painel.

A FAT tem de ter já o GRUB (`EFI/` + `boot/grub/`): é a do Armada instalado, ou um `super.img` modelo no CI. No CI pode correr-se com `SUPER=super.img tb321fu-boot-sync` (aceita um ficheiro de imagem).

Fora do tablet (sem `/dev/disk/by-partlabel/super`, por exemplo no chroot do CI), o script não faz nada e sai sem erro.

## Atualizar a partir do Armada

```bash
./sync-from-armada.sh /caminho/para/armada-tb321fu
```

Se a versão do kernel mudar (`BASE.env`), atualiza também `_linux_sha256` e põe `pkgrel=1`.

## Por testar

- Compilação completa (só se testou a aplicação dos patches).
- Arranque com initramfs do mkinitcpio (o Armada usa dracut; o GRUB aceita `initrd`).
- Se algum firmware de um driver built-in tem de estar no initramfs (no Armada não há nenhum específico do TB321FU).
- O pacote de headers (DKMS) segue o do Arch, simplificado.
