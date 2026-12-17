//! Ícone na bandeja do sistema (StatusNotifierItem): KDE, e barras com suporte a SNI (Waybar, quickshell…).

use async_channel::{Receiver, Sender};
use ksni::blocking::TrayMethods;

#[derive(Debug, Clone, Copy)]
pub enum TrayCmd {
    ToggleAll,
    ToggleKeyboard,
    ToggleTouchpad,
    Quit,
}

struct Tray {
    tx: Sender<TrayCmd>,
}

impl Tray {
    fn send(&self, c: TrayCmd) {
        let _ = self.tx.try_send(c);
    }
}

impl ksni::Tray for Tray {
    fn id(&self) -> String {
        "linuxkeyboard".into()
    }
    fn title(&self) -> String {
        "LinuxKeyboard".into()
    }
    fn icon_name(&self) -> String {
        "input-keyboard".into()
    }
    /// Clique esquerdo.
    fn activate(&mut self, _x: i32, _y: i32) {
        self.send(TrayCmd::ToggleAll);
    }
    fn menu(&self) -> Vec<ksni::MenuItem<Self>> {
        use ksni::menu::*;
        vec![
            StandardItem {
                label: "Mostrar/esconder teclado".into(),
                icon_name: "input-keyboard".into(),
                activate: Box::new(|t: &mut Self| t.send(TrayCmd::ToggleKeyboard)),
                ..Default::default()
            }
            .into(),
            StandardItem {
                label: "Mostrar/esconder touchpad".into(),
                icon_name: "input-mouse".into(),
                activate: Box::new(|t: &mut Self| t.send(TrayCmd::ToggleTouchpad)),
                ..Default::default()
            }
            .into(),
            MenuItem::Separator,
            StandardItem {
                label: "Sair".into(),
                icon_name: "application-exit".into(),
                activate: Box::new(|t: &mut Self| t.send(TrayCmd::Quit)),
                ..Default::default()
            }
            .into(),
        ]
    }
}

/// `None` se não houver bandeja (nenhum StatusNotifierWatcher no D-Bus).
pub fn start() -> Option<Receiver<TrayCmd>> {
    let (tx, rx) = async_channel::unbounded();
    match (Tray { tx }).spawn() {
        Ok(handle) => {
            Box::leak(Box::new(handle)); // se o handle cair, o ícone desaparece
            Some(rx)
        }
        Err(e) => {
            eprintln!("sem ícone na bandeja: {e}");
            None
        }
    }
}
