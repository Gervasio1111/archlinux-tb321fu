# LinuxKeyboard

Teclado virtual flutuante para Wayland (Hyprland, KDE Plasma 6, sway…), em Rust + GTK4 + layer-shell.
As teclas são enviadas via `/dev/uinput`, por isso funciona em qualquer aplicação.

- Janela por cima de tudo, **sem roubar o foco**, posicionável em qualquer ponto (arrastar em "⠿ mover").
- Tamanho: botões −/+, slider em ⚙, ou arrastar o canto ⤡. Opacidade em ⚙.
- Modificadores: toque = próxima tecla; duplo toque = bloqueado; terceiro toque = solta.
- Layouts: PT completo, PT sem numpad, numpad (o botão no topo alterna).

## Correr

    cargo run --release

## Configuração (`~/.config/linuxkeyboard/`)

- `config.toml`: layout, scale, opacity, x, y, cores (`bg_color`, `key_color`, `key_text_color`, `accent_color`), `font`.
- `layouts/*.json`: layouts próprios (mesmo formato de `layouts/pt.json`; um ficheiro com o mesmo nome substitui o embutido).
  Cada tecla: `key` (nome evdev, ex. `KEY_A`) ou `combo` (ex. `["KEY_LEFTCTRL","KEY_C"]`), `l` rótulo, `s` Shift, `a` AltGr, `x y w h` em unidades.
- `tools/gen_layouts.py` regenera os layouts embutidos.

## Rótulos conforme o layout do sistema

O carácter que sai de cada tecla depende do layout de teclado do sistema, porque as teclas vão por uinput como códigos físicos.
Por isso os rótulos acompanham esse layout: o compositor envia a cada cliente o keymap XKB em uso (`wl_keyboard.keymap`), e daí lê-se o carácter de cada tecla sem modificadores, com Shift e com AltGr.
Com o sistema em `pt` aparece Ç, º, ´ e ~. Com `us` aparecem ; ' [ ], e o AltGr fica sem símbolos, porque no `us` o Alt direito não é AltGr.

- As teclas que não são caracteres (Enter, Tab, setas, F1…) mantêm o rótulo do ficheiro do layout.
- A geometria (posição e tamanho das teclas) continua a ser a do ficheiro do layout (ISO, com a tecla `<>`).
- Desliga-se em ⚙ → "Rótulos do layout do sistema" (`follow_system_layout = false`): ficam os rótulos de `layouts/*.json`.
- Com vários layouts configurados (ex. `pt,us`) usa-se o primeiro, porque o compositor só avisa da troca de layout à janela que tem o foco, e o teclado nunca o tem.

## Mostrar/esconder por comando

Correr `linuxkeyboard` outra vez com o teclado aberto mostra-o ou esconde-o (instância única). Serve para atalhos e gestos, por exemplo no Hyprland com hyprgrass:

    exec-once = linuxkeyboard
    hyprgrass-bind = , edge:d:u, exec, linuxkeyboard

## Mostrar/esconder ao focar campos de texto

No KDE Plasma 6, o KWin só dá acesso ao protocolo `zwp_input_method_v1` ao programa que ele próprio lança.

1. `install -Dm755 target/release/linuxkeyboard ~/.local/bin/linuxkeyboard`
2. Criar `~/.local/share/applications/linuxkeyboard.desktop` com `Exec=` (caminho absoluto) e `X-KDE-Wayland-VirtualKeyboard=true`.
3. Definições do Sistema → Teclado → Teclado virtual → escolher "LinuxKeyboard"; terminar sessão e entrar.

No Hyprland e no sway tenta-se `zwp_input_method_v2` (ainda por testar no Hyprland). Só um programa de cada vez o pode usar (não correr fcitx5/ibus em modo Wayland em simultâneo).
Se o compositor não oferecer nenhum dos protocolos, ou com `auto_show = false` no `config.toml`, o teclado fica sempre visível.
O botão 📌 (`pinned`) impede que se esconda sozinho.
