#!/usr/bin/env bash
# Instala o LinuxKeyboard para o utilizador actual (CachyOS/Arch).
set -euo pipefail
cd "$(dirname "$0")"

# -Syu (e não só -S): evita actualizações parciais, que deixam o rustc avariado (llvm-libs desfasado)
sudo pacman -Syu --needed gtk4 gtk4-layer-shell pkgconf base-devel
# O Rust não é instalado aqui (pode vir do pacote 'rust' ou do 'rustup'); tem de existir cargo no PATH.
command -v cargo >/dev/null || { echo "cargo não encontrado: instala 'rust' ou 'rustup' (rustup default stable)"; exit 1; }
cargo build --release
install -Dm755 target/release/linuxkeyboard "$HOME/.local/bin/linuxkeyboard"

# .desktop: aparece no menu e em Definições → Teclado → Teclado virtual (KDE)
install -d "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/linuxkeyboard.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=LinuxKeyboard
Comment=Teclado virtual flutuante
Exec=$HOME/.local/bin/linuxkeyboard
Icon=input-keyboard
Categories=Utility;
X-KDE-Wayland-VirtualKeyboard=true
DESK

# acesso a /dev/uinput (só se ainda não existir)
if [ ! -w /dev/uinput ]; then
  echo 'KERNEL=="uinput", MODE="0660", TAG+="uaccess", OPTIONS+="static_node=uinput"' | sudo tee /etc/udev/rules.d/99-uinput.rules >/dev/null
  sudo modprobe uinput
  sudo udevadm control --reload && sudo udevadm trigger
  echo "Regra udev criada; se der erro de /dev/uinput, termina a sessão e volta a entrar."
fi

echo "Instalado em ~/.local/bin/linuxkeyboard. Corre: linuxkeyboard"
