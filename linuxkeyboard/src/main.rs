mod config;
mod ime;
mod tray;
mod layout;
mod ui;
mod vkbd;
mod xkb;

use gtk4::prelude::*;
use std::cell::RefCell;
use std::rc::Rc;

fn main() -> gtk4::glib::ExitCode {
    // Instância única: correr `linuxkeyboard` com o teclado já aberto só activa a
    // instância que está a correr, que mostra/esconde o teclado (para atalhos e
    // gestos, ex. hyprgrass). Os dispositivos uinput só são criados na primeira.
    let app = gtk4::Application::builder().application_id("org.tb321fu.LinuxKeyboard").build();
    let toggle: RefCell<Option<Rc<dyn Fn()>>> = RefCell::new(None);
    app.connect_activate(move |app| {
        if let Some(t) = toggle.borrow().as_ref() {
            t();
            return;
        }
        let kb = match vkbd::VirtualKeyboard::new() {
            Ok(k) => k,
            Err(e) => {
                eprintln!(
                    "Não foi possível criar o teclado virtual ({e}).\n\
                     Verifica o acesso a /dev/uinput (regra udev com TAG+=\"uaccess\" ou grupo 'input')."
                );
                app.quit();
                return;
            }
        };
        let mouse = vkbd::VirtualMouse::new().map_err(|e| eprintln!("sem rato virtual ({e}); o touchpad fica inactivo")).ok();
        let t = ui::build(app, kb, mouse);
        *toggle.borrow_mut() = Some(t);
    });
    app.run()
}
