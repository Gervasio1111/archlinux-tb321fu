//! Cliente mínimo de input-method: `zwp_input_method_v2` (Hyprland, sway…) ou
//! `zwp_input_method_v1` (KWin). Só serve para saber quando um campo de texto
//! ganha/perde foco, e mostrar/esconder o teclado. As teclas saem por uinput.

use async_channel::{Receiver, Sender};
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{event_created_child, Connection, Dispatch, QueueHandle};
use wayland_protocols_misc::zwp_input_method_v2::client::zwp_input_method_manager_v2::ZwpInputMethodManagerV2;
use wayland_protocols_misc::zwp_input_method_v2::client::zwp_input_method_v2::{self, ZwpInputMethodV2};

#[allow(dead_code, non_upper_case_globals, non_camel_case_types, unused_imports, clippy::all)]
mod proto {
    use wayland_client;
    use wayland_client::protocol::*;

    pub mod __interfaces {
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/input-method-unstable-v1.xml");
    }
    use self::__interfaces::*;

    wayland_scanner::generate_client_code!("protocols/input-method-unstable-v1.xml");
}

use proto::zwp_input_method_context_v1::{self, ZwpInputMethodContextV1};
use proto::zwp_input_method_v1::{self, ZwpInputMethodV1};

#[derive(Debug, Clone, Copy)]
pub enum ImEvent {
    Activate,
    Deactivate,
}

struct State {
    tx: Sender<ImEvent>,
    // v2: o estado só vale no evento `done`
    pending_active: bool,
    active: bool,
    unavailable: bool,
}

impl Dispatch<wl_seat::WlSeat, ()> for State {
    fn event(_: &mut Self, _: &wl_seat::WlSeat, _: wl_seat::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {}
}

impl Dispatch<ZwpInputMethodManagerV2, ()> for State {
    fn event(_: &mut Self, _: &ZwpInputMethodManagerV2, _: <ZwpInputMethodManagerV2 as wayland_client::Proxy>::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {}
}

impl Dispatch<ZwpInputMethodV2, ()> for State {
    fn event(state: &mut Self, _: &ZwpInputMethodV2, event: zwp_input_method_v2::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match event {
            zwp_input_method_v2::Event::Activate => state.pending_active = true,
            zwp_input_method_v2::Event::Deactivate => state.pending_active = false,
            zwp_input_method_v2::Event::Done => {
                if state.pending_active != state.active {
                    state.active = state.pending_active;
                    let ev = if state.active { ImEvent::Activate } else { ImEvent::Deactivate };
                    let _ = state.tx.try_send(ev);
                }
            }
            zwp_input_method_v2::Event::Unavailable => state.unavailable = true,
            _ => {}
        }
    }
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(_: &mut Self, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}

impl Dispatch<ZwpInputMethodV1, ()> for State {
    fn event(state: &mut Self, _: &ZwpInputMethodV1, event: zwp_input_method_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match event {
            zwp_input_method_v1::Event::Activate { .. } => {
                let _ = state.tx.try_send(ImEvent::Activate);
            }
            zwp_input_method_v1::Event::Deactivate { context } => {
                let _ = state.tx.try_send(ImEvent::Deactivate);
                context.destroy();
            }
        }
    }

    event_created_child!(State, ZwpInputMethodV1, [
        zwp_input_method_v1::EVT_ACTIVATE_OPCODE => (ZwpInputMethodContextV1, ()),
    ]);
}

impl Dispatch<ZwpInputMethodContextV1, ()> for State {
    fn event(_: &mut Self, _: &ZwpInputMethodContextV1, _: zwp_input_method_context_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {}
}

/// Liga ao compositor. Devolve `None` se este não oferece `zwp_input_method_v1`
/// (ex.: Hyprland, ou processo não lançado pelo KWin); nesse caso o teclado fica sempre visível.
pub fn start() -> Option<Receiver<ImEvent>> {
    let (tx, rx) = async_channel::unbounded();
    let (ready_tx, ready_rx) = std::sync::mpsc::channel::<bool>();

    std::thread::spawn(move || {
        let setup = (|| {
            let conn = Connection::connect_to_env().ok()?;
            let (globals, mut queue) = registry_queue_init::<State>(&conn).ok()?;
            let qh = queue.handle();
            let mut state = State { tx, pending_active: false, active: false, unavailable: false };

            // 1.º tentativa: input-method v2
            let v2 = globals
                .bind::<ZwpInputMethodManagerV2, _, _>(&qh, 1..=1, ())
                .ok()
                .zip(globals.bind::<wl_seat::WlSeat, _, _>(&qh, 1..=1, ()).ok())
                .map(|(mgr, seat)| mgr.get_input_method(&seat, &qh, ()));
            if let Some(im) = v2 {
                queue.roundtrip(&mut state).ok()?;
                if state.unavailable {
                    eprintln!("input-method v2 indisponível: já há outro teclado/IME a usá-lo");
                } else {
                    eprintln!("a usar zwp_input_method_v2");
                    return Some((conn, queue, state, Box::new(im) as Box<dyn std::any::Any>));
                }
            }
            // 2.ª tentativa: input-method v1 (KWin)
            let im: ZwpInputMethodV1 = globals.bind(&qh, 1..=1, ()).ok()?;
            eprintln!("a usar zwp_input_method_v1");
            Some((conn, queue, state, Box::new(im) as Box<dyn std::any::Any>))
        })();
        let Some((conn, mut queue, mut state, _im)) = setup else {
            let _ = ready_tx.send(false);
            return;
        };
        let _ = ready_tx.send(true);
        let _keep = conn;
        while queue.blocking_dispatch(&mut state).is_ok() {}
        eprintln!("ligação input-method terminada");
    });

    ready_rx.recv().ok().filter(|ok| *ok).map(|_| rx)
}
