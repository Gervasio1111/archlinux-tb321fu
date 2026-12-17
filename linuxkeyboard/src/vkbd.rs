use evdev::uinput::VirtualDevice;
use evdev::{AttributeSet, EventType, InputEvent, KeyCode, RelativeAxisCode};
use std::io;

/// Teclado virtual criado via /dev/uinput (funciona em Wayland, X11 e consola).
pub struct VirtualKeyboard {
    dev: VirtualDevice,
}

impl VirtualKeyboard {
    pub fn new() -> io::Result<Self> {
        let mut keys = AttributeSet::<KeyCode>::new();
        for code in 1..=0x2ff {
            keys.insert(KeyCode::new(code));
        }
        let dev = VirtualDevice::builder()?
            .name("LinuxKeyboard Virtual Keyboard")
            .with_keys(&keys)?
            .build()?;
        Ok(Self { dev })
    }

    pub fn send(&mut self, key: KeyCode, down: bool) {
        let ev = InputEvent::new(EventType::KEY.0, key.code(), i32::from(down));
        if let Err(e) = self.dev.emit(&[ev]) {
            eprintln!("erro uinput: {e}");
        }
    }
}

/// Rato/touchpad virtual (movimento relativo, botões e scroll).
pub struct VirtualMouse {
    dev: VirtualDevice,
}

impl VirtualMouse {
    pub fn new() -> io::Result<Self> {
        let mut keys = AttributeSet::<KeyCode>::new();
        for k in [KeyCode::BTN_LEFT, KeyCode::BTN_RIGHT, KeyCode::BTN_MIDDLE, KeyCode::BTN_SIDE, KeyCode::BTN_EXTRA] {
            keys.insert(k);
        }
        let mut rel = AttributeSet::<RelativeAxisCode>::new();
        for a in [RelativeAxisCode::REL_X, RelativeAxisCode::REL_Y, RelativeAxisCode::REL_WHEEL, RelativeAxisCode::REL_HWHEEL] {
            rel.insert(a);
        }
        let dev = VirtualDevice::builder()?
            .name("LinuxKeyboard Virtual Mouse")
            .with_keys(&keys)?
            .with_relative_axes(&rel)?
            .build()?;
        Ok(Self { dev })
    }

    fn emit(&mut self, evs: &[InputEvent]) {
        if !evs.is_empty() {
            if let Err(e) = self.dev.emit(evs) {
                eprintln!("erro uinput (rato): {e}");
            }
        }
    }

    pub fn motion(&mut self, dx: i32, dy: i32) {
        let mut v = vec![];
        if dx != 0 {
            v.push(InputEvent::new(EventType::RELATIVE.0, RelativeAxisCode::REL_X.0, dx));
        }
        if dy != 0 {
            v.push(InputEvent::new(EventType::RELATIVE.0, RelativeAxisCode::REL_Y.0, dy));
        }
        self.emit(&v);
    }

    /// `wheel` > 0 sobe, < 0 desce; `hwheel` > 0 vai para a direita.
    pub fn scroll(&mut self, wheel: i32, hwheel: i32) {
        let mut v = vec![];
        if wheel != 0 {
            v.push(InputEvent::new(EventType::RELATIVE.0, RelativeAxisCode::REL_WHEEL.0, wheel));
        }
        if hwheel != 0 {
            v.push(InputEvent::new(EventType::RELATIVE.0, RelativeAxisCode::REL_HWHEEL.0, hwheel));
        }
        self.emit(&v);
    }

    pub fn button(&mut self, key: KeyCode, down: bool) {
        self.emit(&[InputEvent::new(EventType::KEY.0, key.code(), i32::from(down))]);
    }
}

/// BTN_LEFT..BTN_TASK: tratadas pelo rato virtual e não pelo teclado.
pub fn is_mouse_button(k: KeyCode) -> bool {
    (0x110..=0x117).contains(&k.code())
}
