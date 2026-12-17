#!/usr/bin/env python3
"""Gera layouts/*.json. Cada tecla: key (evdev), l (label), s (shift), a (altgr), x,y,w,h em unidades."""
import json, pathlib

out = pathlib.Path(__file__).resolve().parent.parent / "layouts"

def K(key, l, x, y, w=1.0, h=1.0, s=None, a=None, **kw):
    d = {"key": key, "l": l, "x": x, "y": y, "w": w, "h": h}
    if s: d["s"] = s
    if a: d["a"] = a
    d.update(kw)
    return d

def main_block():
    keys = []
    # linha de F
    keys.append(K("KEY_ESC", "Esc", 0, 0))
    fx = 2.0
    for g in range(3):
        for i in range(4):
            n = g * 4 + i + 1
            keys.append(K(f"KEY_F{n}", f"F{n}", fx, 0)); fx += 1
        fx += 0.5
    y = 1.5
    nums = [("KEY_GRAVE", "\\", "|", None), ("KEY_1", "1", "!", None), ("KEY_2", "2", '"', "@"),
            ("KEY_3", "3", "#", "£"), ("KEY_4", "4", "$", "§"), ("KEY_5", "5", "%", "€"),
            ("KEY_6", "6", "&", None), ("KEY_7", "7", "/", "{"), ("KEY_8", "8", "(", "["),
            ("KEY_9", "9", ")", "]"), ("KEY_0", "0", "=", "}"), ("KEY_MINUS", "'", "?", None),
            ("KEY_EQUAL", "«", "»", None)]
    for i, (k, l, s, a) in enumerate(nums):
        keys.append(K(k, l, i, y, s=s, a=a))
    keys.append(K("KEY_BACKSPACE", "⌫", 13, y, 2.0))
    # linha Q
    y = 2.5
    keys.append(K("KEY_TAB", "Tab", 0, y, 1.5))
    row = [("KEY_Q","Q",None,None),("KEY_W","W",None,None),("KEY_E","E",None,"€"),("KEY_R","R",None,None),
           ("KEY_T","T",None,None),("KEY_Y","Y",None,None),("KEY_U","U",None,None),("KEY_I","I",None,None),
           ("KEY_O","O",None,None),("KEY_P","P",None,None),("KEY_LEFTBRACE","+","*","¨"),
           ("KEY_RIGHTBRACE","´","`",None)]
    for i, (k, l, s, a) in enumerate(row):
        keys.append(K(k, l, 1.5 + i, y, s=s, a=a))
    keys.append(K("KEY_ENTER", "⏎", 13.5, y, 1.5))
    # linha A
    y = 3.5
    keys.append(K("KEY_CAPSLOCK", "Caps", 0, y, 1.75))
    row = [("KEY_A","A",None,None),("KEY_S","S",None,None),("KEY_D","D",None,None),("KEY_F","F",None,None),
           ("KEY_G","G",None,None),("KEY_H","H",None,None),("KEY_J","J",None,None),("KEY_K","K",None,None),
           ("KEY_L","L",None,None),("KEY_SEMICOLON","Ç",None,None),("KEY_APOSTROPHE","º","ª",None),
           ("KEY_BACKSLASH","~","^",None)]
    for i, (k, l, s, a) in enumerate(row):
        keys.append(K(k, l, 1.75 + i, y, s=s, a=a))
    keys.append(K("KEY_ENTER", "⏎", 13.75, y, 1.25))
    # linha Z
    y = 4.5
    keys.append(K("KEY_LEFTSHIFT", "⇧", 0, y, 1.25))
    keys.append(K("KEY_102ND", "<", 1.25, y, s=">"))
    row = [("KEY_Z","Z"),("KEY_X","X"),("KEY_C","C"),("KEY_V","V"),("KEY_B","B"),("KEY_N","N"),("KEY_M","M"),
           ("KEY_COMMA", ",", ";"),("KEY_DOT", ".", ":"),("KEY_SLASH", "-", "_")]
    for i, t in enumerate(row):
        keys.append(K(t[0], t[1], 2.25 + i, y, s=t[2] if len(t) > 2 else None))
    keys.append(K("KEY_RIGHTSHIFT", "⇧", 12.25, y, 2.75))
    # linha espaço
    y = 5.5
    keys.append(K("KEY_LEFTCTRL", "Ctrl", 0, y, 1.25))
    keys.append(K("KEY_LEFTMETA", "Super", 1.25, y, 1.25))
    keys.append(K("KEY_LEFTALT", "Alt", 2.5, y, 1.25))
    keys.append(K("KEY_SPACE", "", 3.75, y, 6.25))
    keys.append(K("KEY_RIGHTALT", "AltGr", 10, y, 1.25))
    keys.append(K("KEY_RIGHTMETA", "Super", 11.25, y, 1.25))
    keys.append(K("KEY_COMPOSE", "Menu", 12.5, y, 1.25))
    keys.append(K("KEY_RIGHTCTRL", "Ctrl", 13.75, y, 1.25))
    return keys

def nav_block(x0, arrows_only=False):
    keys = []
    if not arrows_only:
        for i, (k, l) in enumerate([("KEY_SYSRQ", "PrtSc"), ("KEY_SCROLLLOCK", "ScrLk"), ("KEY_PAUSE", "Pause")]):
            keys.append(K(k, l, x0 + i, 0))
        for i, (k, l) in enumerate([("KEY_INSERT", "Ins"), ("KEY_HOME", "Home"), ("KEY_PAGEUP", "PgUp")]):
            keys.append(K(k, l, x0 + i, 1.5))
        for i, (k, l) in enumerate([("KEY_DELETE", "Del"), ("KEY_END", "End"), ("KEY_PAGEDOWN", "PgDn")]):
            keys.append(K(k, l, x0 + i, 2.5))
    keys.append(K("KEY_UP", "▲", x0 + 1, 4.5))
    keys.append(K("KEY_LEFT", "◀", x0, 5.5))
    keys.append(K("KEY_DOWN", "▼", x0 + 1, 5.5))
    keys.append(K("KEY_RIGHT", "▶", x0 + 2, 5.5))
    return keys

def numpad(x0, y0=1.5):
    r = lambda i: y0 + i
    return [
        K("KEY_NUMLOCK", "Num", x0, r(0)), K("KEY_KPSLASH", "/", x0 + 1, r(0)),
        K("KEY_KPASTERISK", "*", x0 + 2, r(0)), K("KEY_KPMINUS", "-", x0 + 3, r(0)),
        K("KEY_KP7", "7", x0, r(1)), K("KEY_KP8", "8", x0 + 1, r(1)), K("KEY_KP9", "9", x0 + 2, r(1)),
        K("KEY_KPPLUS", "+", x0 + 3, r(1), h=2.0),
        K("KEY_KP4", "4", x0, r(2)), K("KEY_KP5", "5", x0 + 1, r(2)), K("KEY_KP6", "6", x0 + 2, r(2)),
        K("KEY_KP1", "1", x0, r(3)), K("KEY_KP2", "2", x0 + 1, r(3)), K("KEY_KP3", "3", x0 + 2, r(3)),
        K("KEY_KPENTER", "⏎", x0 + 3, r(3), h=2.0),
        K("KEY_KP0", "0", x0, r(4), 2.0), K("KEY_KPDOT", ",", x0 + 2, r(4)),
    ]

def pad(kind, x, y, w, h):
    return {"kind": kind, "x": x, "y": y, "w": w, "h": h}

def touchpad(x0, y0=1.5):
    """No lugar do numpad: superfície + faixa de scroll + botões esquerdo/direito."""
    pads = [pad("touchpad", x0, y0, 3.5, 4.0), pad("vscroll", x0 + 3.6, y0, 0.4, 4.0)]
    keys = [K("BTN_LEFT", "Esq", x0, y0 + 4.0, 1.75), K("BTN_MIDDLE", "", x0 + 1.75, y0 + 4.0, 0.5),
            K("BTN_RIGHT", "Dir", x0 + 2.25, y0 + 4.0, 1.75)]
    return keys, pads

def save(name, title, keys, pads=()):
    w = max([k["x"] + k["w"] for k in keys] + [p["x"] + p["w"] for p in pads])
    h = max([k["y"] + k["h"] for k in keys] + [p["y"] + p["h"] for p in pads])
    d = {"name": title, "width": w, "height": h, "keys": keys}
    if pads:
        d["pads"] = list(pads)
    (out / f"{name}.json").write_text(json.dumps(d, ensure_ascii=False, indent=1) + "\n")

save("pt", "PT completo", main_block() + nav_block(15.5) + numpad(19.0))
save("pt-compact", "PT sem numpad", main_block() + nav_block(15.5))
save("numpad", "Numpad", numpad(0.0, 0.0) + [K("KEY_BACKSPACE", "⌫", 4.25, 0, 1.5), K("KEY_TAB", "Tab", 4.25, 1, 1.5), K("KEY_ESC", "Esc", 4.25, 2, 1.5)])

_tk, _tp = touchpad(19.0)
save("pt-touchpad", "PT + touchpad", main_block() + nav_block(15.5) + _tk, _tp)

# touchpad para janela separada (não aparece na lista de layouts do teclado)
_k, _p = touchpad(0.0, 0.0)
save("touchpad", "Touchpad", _k, _p)
