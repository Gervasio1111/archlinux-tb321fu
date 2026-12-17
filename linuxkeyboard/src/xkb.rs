//! Rótulos das teclas a partir do layout de teclado do sistema.
//!
//! O compositor envia a cada cliente o keymap XKB que está a usar (evento
//! `wl_keyboard.keymap`, igual em Hyprland, KWin, sway…). Daqui tira-se, para
//! cada tecla evdev, o carácter sem modificadores, com Shift e com AltGr, por
//! isso os rótulos acompanham o layout configurado (pt, us, es, de…).

use async_channel::{Receiver, Sender};
use std::collections::HashMap;
use std::io::Read;
use std::os::fd::OwnedFd;
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::{wl_keyboard, wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, QueueHandle, WEnum};
use xkbcommon::xkb;

/// Rótulos de uma tecla num layout.
#[derive(Debug, Clone, Default)]
pub struct KeyLabels {
    pub base: String,
    /// `None` quando é só a maiúscula de `base` (letras).
    pub shift: Option<String>,
    pub altgr: Option<String>,
}

/// Um layout (grupo XKB): nome e rótulos por código evdev.
#[derive(Debug, Clone, Default)]
pub struct LayoutLabels {
    pub name: String,
    pub keys: HashMap<u16, KeyLabels>,
}

#[derive(Debug)]
pub enum XkbEvent {
    /// Novo keymap: um elemento por layout configurado.
    Keymap(Vec<LayoutLabels>),
    /// Layout activo (só chega quando o compositor nos envia os modificadores).
    Group(usize),
}

const EVDEV_OFFSET: u32 = 8;
const KEY_LEFTSHIFT: u32 = 42;
const KEY_RIGHTALT: u32 = 100;

/// Teclas mortas não produzem texto sozinhas: mostra-se o acento.
fn dead_key_label(name: &str) -> Option<&'static str> {
    Some(match name.strip_prefix("dead_")? {
        "acute" => "´",
        "grave" => "`",
        "circumflex" => "^",
        "tilde" => "~",
        "diaeresis" => "¨",
        "cedilla" => "¸",
        "abovering" => "°",
        "caron" => "ˇ",
        "doubleacute" => "˝",
        "macron" => "¯",
        "breve" => "˘",
        "abovedot" => "˙",
        "ogonek" => "˛",
        _ => return None,
    })
}

/// Texto visível de uma tecla num estado, ou `None` se não for um carácter
/// (Enter, Tab, setas, teclas de função, espaço…).
fn label_in(state: &xkb::State, kc: xkb::Keycode) -> Option<String> {
    let s = state.key_get_utf8(kc);
    if !s.is_empty() {
        let printable = s.chars().all(|c| !c.is_control() && !c.is_whitespace());
        return printable.then_some(s);
    }
    let name = xkb::keysym_get_name(state.key_get_one_sym(kc));
    dead_key_label(&name).map(str::to_string)
}

fn state_for(keymap: &xkb::Keymap, group: u32, shift: bool, altgr: bool) -> xkb::State {
    let mut st = xkb::State::new(keymap);
    st.update_mask(0, 0, 0, 0, 0, group);
    // Premir as teclas físicas (em vez de máscaras) dá o mesmo que o teclado
    // virtual envia: no "us" o Alt direito não é AltGr e não há 3.º nível.
    if shift {
        st.update_key(xkb::Keycode::new(KEY_LEFTSHIFT + EVDEV_OFFSET), xkb::KeyDirection::Down);
    }
    if altgr {
        st.update_key(xkb::Keycode::new(KEY_RIGHTALT + EVDEV_OFFSET), xkb::KeyDirection::Down);
    }
    st
}

pub fn labels_from_keymap(text: String) -> Option<Vec<LayoutLabels>> {
    let ctx = xkb::Context::new(xkb::CONTEXT_NO_FLAGS);
    let keymap = xkb::Keymap::new_from_string(&ctx, text, xkb::KEYMAP_FORMAT_TEXT_V1, xkb::KEYMAP_COMPILE_NO_FLAGS)?;
    let mut out = Vec::new();
    for g in 0..keymap.num_layouts() {
        let plain = state_for(&keymap, g, false, false);
        let shifted = state_for(&keymap, g, true, false);
        let third = state_for(&keymap, g, false, true);
        let mut keys = HashMap::new();
        for code in 1u32..256 {
            let kc = xkb::Keycode::new(code + EVDEV_OFFSET);
            let Some(base) = label_in(&plain, kc) else { continue };
            let shift = label_in(&shifted, kc).filter(|s| *s != base && *s != base.to_uppercase());
            let altgr = label_in(&third, kc).filter(|s| *s != base);
            keys.insert(code as u16, KeyLabels { base, shift, altgr });
        }
        out.push(LayoutLabels { name: keymap.layout_get_name(g).to_string(), keys });
    }
    Some(out)
}

struct State {
    tx: Sender<XkbEvent>,
    keyboard: Option<wl_keyboard::WlKeyboard>,
    group: Option<u32>,
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(_: &mut Self, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}

impl Dispatch<wl_seat::WlSeat, ()> for State {
    fn event(state: &mut Self, seat: &wl_seat::WlSeat, event: wl_seat::Event, _: &(), _: &Connection, qh: &QueueHandle<Self>) {
        if let wl_seat::Event::Capabilities { capabilities: WEnum::Value(caps) } = event {
            if caps.contains(wl_seat::Capability::Keyboard) && state.keyboard.is_none() {
                state.keyboard = Some(seat.get_keyboard(qh, ()));
            }
        }
    }
}

fn read_keymap(fd: OwnedFd, size: u32) -> Option<String> {
    let mut buf = Vec::with_capacity(size as usize);
    std::fs::File::from(fd).take(u64::from(size)).read_to_end(&mut buf).ok()?;
    while buf.last() == Some(&0) {
        buf.pop();
    }
    String::from_utf8(buf).ok()
}

impl Dispatch<wl_keyboard::WlKeyboard, ()> for State {
    fn event(state: &mut Self, _: &wl_keyboard::WlKeyboard, event: wl_keyboard::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match event {
            wl_keyboard::Event::Keymap { format: WEnum::Value(wl_keyboard::KeymapFormat::XkbV1), fd, size } => {
                match read_keymap(fd, size).and_then(labels_from_keymap) {
                    Some(layouts) => {
                        let names: Vec<_> = layouts.iter().map(|l| l.name.as_str()).collect();
                        eprintln!("layout do sistema: {}", names.join(", "));
                        let _ = state.tx.try_send(XkbEvent::Keymap(layouts));
                    }
                    None => eprintln!("keymap do compositor ilegível; ficam os rótulos do layout"),
                }
            }
            wl_keyboard::Event::Modifiers { group, .. } if state.group != Some(group) => {
                state.group = Some(group);
                let _ = state.tx.try_send(XkbEvent::Group(group as usize));
            }
            _ => {}
        }
    }
}

/// Liga ao compositor numa thread própria e recebe o keymap (e mudanças dele).
pub fn start() -> Receiver<XkbEvent> {
    let (tx, rx) = async_channel::unbounded();
    std::thread::spawn(move || {
        let Ok(conn) = Connection::connect_to_env() else {
            eprintln!("sem ligação Wayland para ler o layout do sistema");
            return;
        };
        let Ok((globals, mut queue)) = registry_queue_init::<State>(&conn) else { return };
        let qh = queue.handle();
        if globals.bind::<wl_seat::WlSeat, _, _>(&qh, 1..=7, ()).is_err() {
            eprintln!("compositor sem wl_seat: ficam os rótulos do layout");
            return;
        }
        let mut state = State { tx, keyboard: None, group: None };
        while queue.blocking_dispatch(&mut state).is_ok() {}
    });
    rx
}
