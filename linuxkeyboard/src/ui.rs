use crate::config::{self, Config, THEMES};
use crate::ime::{self, ImEvent};
use crate::tray::{self, TrayCmd};
use crate::layout::{self, KeyDef, Layout, PadDef};
use crate::vkbd::{is_mouse_button, VirtualKeyboard, VirtualMouse};
use crate::xkb::{self, LayoutLabels, XkbEvent};
use evdev::KeyCode;
use gtk4::prelude::*;
use gtk4::{gdk, glib, Align};
use gtk4_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap};
use std::rc::Rc;
use std::str::FromStr;
use std::time::{Duration, Instant};

const UNIT: f64 = 56.0; // píxeis por unidade de tecla a escala 1.0
const MIN_SCALE: f64 = 0.4;
const MAX_SCALE: f64 = 3.0;
/// Mover/redimensionar uma layer-surface só se reflecte umas frames depois, e o
/// GestureDrag mede o deslocamento no referencial da janela (que se move com o
/// dedo). Até a mudança ser aplicada, os eventos ainda trazem o deslocamento já
/// usado; somá-lo outra vez fazia a janela andar 3-4x mais do que o dedo.
/// Por isso, depois de cada mudança, ignoram-se eventos durante DRAG_SETTLE:
/// o deslocamento é cumulativo, por isso nada se perde.
const DRAG_SETTLE: Duration = Duration::from_millis(50);

/// Porta: aberta = pode aplicar-se a próxima mudança; fecha-se durante DRAG_SETTLE.
fn drag_gate_try(gate: &Rc<Cell<bool>>) -> bool {
    if gate.get() {
        return false;
    }
    gate.set(true);
    let g = gate.clone();
    glib::timeout_add_local_once(DRAG_SETTLE, move || g.set(false));
    true
}

/// Hyprland mede um toque sempre a partir do sítio onde a superfície estava
/// quando o dedo pousou: o deslocamento do GestureDrag é então o do dedo no
/// ecrã, e a janela vai para (origem + deslocamento). Somá-lo à posição atual
/// a cada evento fazia-a fugir do ecrã. O KWin (e o rato/caneta) medem no
/// referencial atual da janela: aí aplica-se o caminho com DRAG_SETTLE.
/// LINUXKEYBOARD_DRAG=anchored|relative força um dos dois.
fn drag_anchored(g: &gtk4::GestureDrag) -> bool {
    match std::env::var("LINUXKEYBOARD_DRAG").as_deref() {
        Ok("anchored") => return true,
        Ok("relative") => return false,
        _ => {}
    }
    std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some()
        && g.current_event_device()
            .is_some_and(|d| d.source() == gdk::InputSource::Touchscreen)
}

/// Arrastar `widget` move uma janela: `get` dá a posição atual, `set` aplica.
fn attach_move(
    widget: &impl IsA<gtk4::Widget>,
    get: impl Fn() -> (i32, i32) + 'static,
    set: impl Fn(i32, i32) + 'static,
    end: impl Fn() + 'static,
) {
    let drag = gtk4::GestureDrag::new();
    let gate = Rc::new(Cell::new(false));
    let origin = Rc::new(Cell::new(None::<(i32, i32)>)); // Some = ancorado
    let get = Rc::new(get);
    {
        let (origin, get) = (origin.clone(), get.clone());
        drag.connect_drag_begin(move |g, _, _| origin.set(drag_anchored(g).then(|| get())));
    }
    drag.connect_drag_update(move |_, dx, dy| {
        if let Some((x0, y0)) = origin.get() {
            set(x0 + dx.round() as i32, y0 + dy.round() as i32);
            return;
        }
        if (dx.abs() < 1.0 && dy.abs() < 1.0) || !drag_gate_try(&gate) {
            return;
        }
        let (x, y) = get();
        set(x + dx.round() as i32, y + dy.round() as i32);
    });
    drag.connect_drag_end(move |_, _, _| end());
    widget.add_controller(drag);
}

/// Arrastar `widget` na horizontal muda a escala: `get` dá (escala, largura).
fn attach_scale(
    widget: &impl IsA<gtk4::Widget>,
    get: impl Fn() -> (f64, f64) + 'static,
    set: impl Fn(f64) + 'static,
    end: impl Fn() + 'static,
) {
    let drag = gtk4::GestureDrag::new();
    let gate = Rc::new(Cell::new(false));
    let origin = Rc::new(Cell::new(None::<(f64, f64)>));
    let get = Rc::new(get);
    {
        let (origin, get) = (origin.clone(), get.clone());
        drag.connect_drag_begin(move |g, _, _| origin.set(drag_anchored(g).then(|| get())));
    }
    drag.connect_drag_update(move |_, dx, _| {
        if let Some((s0, w0)) = origin.get() {
            set(s0 * (1.0 + dx / w0));
            return;
        }
        if dx.abs() < 1.0 || !drag_gate_try(&gate) {
            return;
        }
        let (s, w) = get();
        set(s * (1.0 + dx / w));
    });
    drag.connect_drag_end(move |_, _, _| end());
    widget.add_controller(drag);
}

#[derive(Clone, Copy, PartialEq)]
enum ModState {
    Off,
    Once,   // toque único: vale para a próxima tecla
    Locked, // duplo toque: fica activo
}

struct KeyWidget {
    def: KeyDef,
    widget: gtk4::Overlay,
    main: gtk4::Label,
    sub_shift: gtk4::Label,
    sub_altgr: gtk4::Label,
    down: Cell<bool>,
}

struct PadWin {
    window: gtk4::ApplicationWindow,
    fixed: gtk4::Fixed,
    keys: RefCell<Vec<Rc<KeyWidget>>>,
    pads: RefCell<Vec<(PadDef, gtk4::Box)>>,
}

struct Ui {
    app: gtk4::Application,
    window: gtk4::ApplicationWindow,
    fixed: gtk4::Fixed,
    layout_btn: gtk4::Button,
    css: gtk4::CssProvider,
    cfg: RefCell<Config>,
    layouts: BTreeMap<String, Layout>,
    vk: RefCell<VirtualKeyboard>,
    mouse: RefCell<Option<VirtualMouse>>,
    pads: RefCell<Vec<(PadDef, gtk4::Box)>>,
    keys: RefCell<Vec<Rc<KeyWidget>>>,
    mods: RefCell<HashMap<KeyCode, ModState>>,
    size_scale: RefCell<Option<gtk4::Scale>>,
    hide_gen: Cell<u32>,
    /// true quando o compositor nos avisa do foco em campos de texto (o ✕ só esconde).
    im_active: Cell<bool>,
    /// Há ícone na bandeja: dá para voltar a abrir por lá, por isso o ✕ só esconde.
    tray_active: Cell<bool>,
    layout_lbl: gtk4::Label,
    pad_layout: Layout,
    pad_sw: gtk4::Switch,
    padwin: RefCell<Option<Rc<PadWin>>>,
    main_dims: Cell<(f64, f64)>,
    /// Estado do Caps Lock (alternado pelas nossas teclas e sincronizado com o LED, se existir).
    caps: Cell<bool>,
    caps_touched: Cell<Instant>,
    /// Rótulos do layout de teclado do sistema (um por layout XKB), vindos do compositor.
    sys_layouts: RefCell<Vec<LayoutLabels>>,
    sys_group: Cell<usize>,
}

/// Devolve a função que mostra/esconde tudo (usada quando a app é lançada outra vez).
pub fn build(app: &gtk4::Application, vk: VirtualKeyboard, mouse: Option<VirtualMouse>) -> Rc<dyn Fn()> {
    let cfg = Config::load();
    let layouts = layout::load_all(&config::dir().join("layouts"));

    let window = gtk4::ApplicationWindow::builder().application(app).decorated(false).build();
    window.init_layer_shell();
    window.set_namespace(Some("linuxkeyboard"));
    window.set_layer(Layer::Overlay);
    window.set_keyboard_mode(KeyboardMode::None); // nunca rouba o foco
    window.set_anchor(Edge::Top, true);
    window.set_anchor(Edge::Left, true);

    let css = gtk4::CssProvider::new();
    gtk4::style_context_add_provider_for_display(
        &gdk::Display::default().expect("sem display"),
        &css,
        gtk4::STYLE_PROVIDER_PRIORITY_APPLICATION,
    );

    let root = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
    root.add_css_class("root");
    let bar = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
    bar.add_css_class("bar");
    let fixed = gtk4::Fixed::new();
    root.append(&bar);
    root.append(&fixed);
    window.set_child(Some(&root));

    let handle = gtk4::Label::new(Some("⠿  mover"));
    handle.add_css_class("handle");
    handle.set_hexpand(true);
    handle.set_halign(Align::Fill);
    let layout_btn = gtk4::Button::new();
    let padbtn = gtk4::Button::with_label("🖱");
    padbtn.set_tooltip_text(Some("Abrir/esconder o touchpad"));
    let minus = gtk4::Button::with_label("−");
    let plus = gtk4::Button::with_label("+");
    let grip = gtk4::Label::new(Some("⤡"));
    grip.add_css_class("handle");
    let pin = gtk4::ToggleButton::with_label("📌");
    pin.set_active(ui_pinned_default(&cfg));
    pin.set_tooltip_text(Some("Manter sempre visível"));
    let close = gtk4::Button::with_label("✕");
    let settings = gtk4::MenuButton::new();
    settings.set_label("⚙");
    for b in [&layout_btn, &padbtn, &minus, &plus, &close] {
        b.add_css_class("barbtn");
    }
    settings.add_css_class("barbtn");
    pin.add_css_class("barbtn");
    bar.append(&handle);
    for w in [layout_btn.upcast_ref::<gtk4::Widget>(), padbtn.upcast_ref(), minus.upcast_ref(), plus.upcast_ref(), settings.upcast_ref(), pin.upcast_ref(), grip.upcast_ref(), close.upcast_ref()] {
        bar.append(w);
    }

    let ui = Rc::new(Ui {
        app: app.clone(),
        window: window.clone(),
        fixed,
        layout_btn,
        css,
        cfg: RefCell::new(cfg),
        layouts,
        vk: RefCell::new(vk),
        mouse: RefCell::new(mouse),
        pads: RefCell::new(vec![]),
        keys: RefCell::new(vec![]),
        mods: RefCell::new(HashMap::new()),
        size_scale: RefCell::new(None),
        hide_gen: Cell::new(0),
        im_active: Cell::new(false),
        tray_active: Cell::new(false),
        layout_lbl: gtk4::Label::new(None),
        pad_layout: layout::touchpad_layout(&config::dir().join("layouts")),
        pad_sw: gtk4::Switch::new(),
        padwin: RefCell::new(None),
        main_dims: Cell::new((1.0, 1.0)),
        caps: Cell::new(false),
        caps_touched: Cell::new(Instant::now()),
        sys_layouts: RefCell::new(vec![]),
        sys_group: Cell::new(0),
    });

    // popover de definições
    let pop = gtk4::Popover::new();
    // Sem foco de teclado, o compositor desfaz o "grab" do popup e este fecharia logo:
    // fecha-se com o botão ⚙ ou com "Fechar".
    pop.set_autohide(false);
    let pbox = gtk4::Box::new(gtk4::Orientation::Vertical, 6);
    pbox.set_margin_start(10);
    pbox.set_margin_end(10);
    pbox.set_margin_top(10);
    pbox.set_margin_bottom(10);
    pbox.set_width_request(260);
    let close_pop = gtk4::Button::with_label("Fechar definições");
    {
        let pop = pop.clone();
        close_pop.connect_clicked(move |_| pop.popdown());
    }
    pbox.append(&close_pop);
    let (size_scale, op_scale) = (
        gtk4::Scale::with_range(gtk4::Orientation::Horizontal, MIN_SCALE, MAX_SCALE, 0.05),
        gtk4::Scale::with_range(gtk4::Orientation::Horizontal, 0.3, 1.0, 0.05),
    );
    size_scale.set_value(ui.cfg.borrow().scale);
    op_scale.set_value(ui.cfg.borrow().opacity);
    pbox.append(&gtk4::Label::new(Some("Tamanho")));
    pbox.append(&size_scale);
    pbox.append(&gtk4::Label::new(Some("Opacidade")));
    pbox.append(&op_scale);
    // aparência
    let syncs: Rc<RefCell<Vec<Box<dyn Fn(&Config)>>>> = Rc::default();
    pbox.append(&section("Layout do teclado"));
    {
        let row = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
        let (prev, next) = (gtk4::Button::with_label("◀"), gtk4::Button::with_label("▶"));
        ui.layout_lbl.set_hexpand(true);
        for (b, step) in [(&prev, -1i32), (&next, 1)] {
            let ui2 = ui.clone();
            b.connect_clicked(move |_| {
                let ids: Vec<&String> = ui2.layouts.keys().collect();
                let cur = ui2.cfg.borrow().layout.clone();
                let i = ids.iter().position(|k| **k == cur).unwrap_or(0) as i32;
                let n = ids.len() as i32;
                let id = ids[((i + step).rem_euclid(n)) as usize].clone();
                ui2.cfg.borrow_mut().layout = id;
                ui2.cfg.borrow().save();
                rebuild_keys(&ui2);
            });
        }
        row.append(&prev);
        row.append(&ui.layout_lbl);
        row.append(&next);
        pbox.append(&row);
    }

    // cores: escolher o alvo e ajustar com sliders (sem popups aninhados, que se fecham sem foco)
    pbox.append(&section("Cores"));
    type Field = fn(&mut Config) -> &mut String;
    let targets: [(&str, Field); 4] = [
        ("Fundo", |c| &mut c.bg_color),
        ("Teclas", |c| &mut c.key_color),
        ("Texto", |c| &mut c.key_text_color),
        ("Destaque", |c| &mut c.accent_color),
    ];
    let target = Rc::new(Cell::new(0usize));
    let loading = Rc::new(Cell::new(false));
    let chan: Vec<gtk4::Scale> = [("R", 255.0), ("G", 255.0), ("B", 255.0), ("A", 100.0)]
        .iter()
        .map(|(_, max)| gtk4::Scale::with_range(gtk4::Orientation::Horizontal, 0.0, *max, 1.0))
        .collect();
    let load_sliders = {
        let (target, loading, chan) = (target.clone(), loading.clone(), chan.clone());
        move |c: &Config| {
            let mut c = c.clone();
            let rgba = gdk::RGBA::parse(field_of(&targets, target.get())(&mut c).as_str()).unwrap_or(gdk::RGBA::BLACK);
            loading.set(true);
            chan[0].set_value(f64::from(rgba.red()) * 255.0);
            chan[1].set_value(f64::from(rgba.green()) * 255.0);
            chan[2].set_value(f64::from(rgba.blue()) * 255.0);
            chan[3].set_value(f64::from(rgba.alpha()) * 100.0);
            loading.set(false);
        }
    };
    let load_sliders = Rc::new(load_sliders);
    {
        let row = gtk4::Box::new(gtk4::Orientation::Horizontal, 4);
        row.set_homogeneous(true);
        let mut first: Option<gtk4::ToggleButton> = None;
        for (i, (name, _)) in targets.iter().enumerate() {
            let b = gtk4::ToggleButton::with_label(name);
            match &first {
                Some(f) => b.set_group(Some(f)),
                None => {
                    b.set_active(true);
                    first = Some(b.clone());
                }
            }
            let (ui2, target, load) = (ui.clone(), target.clone(), load_sliders.clone());
            b.connect_toggled(move |b| {
                if b.is_active() {
                    target.set(i);
                    let c = ui2.cfg.borrow().clone();
                    load(&c);
                }
            });
            row.append(&b);
        }
        pbox.append(&row);
    }
    for (i, sc) in chan.iter().enumerate() {
        let row = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
        let l = gtk4::Label::new(Some(["R", "G", "B", "A"][i]));
        sc.set_hexpand(true);
        sc.set_draw_value(false);
        {
            let (ui2, target, loading, chan) = (ui.clone(), target.clone(), loading.clone(), chan.clone());
            sc.connect_value_changed(move |_| {
                if loading.get() {
                    return;
                }
                let (r, g, b) = (chan[0].value() as u8, chan[1].value() as u8, chan[2].value() as u8);
                let a = chan[3].value() / 100.0;
                let css = if a >= 0.995 { format!("#{r:02x}{g:02x}{b:02x}") } else { format!("rgba({r},{g},{b},{a:.2})") };
                *field_of(&targets, target.get())(&mut ui2.cfg.borrow_mut()) = css;
                restyle(&ui2);
            });
        }
        row.append(&l);
        row.append(sc);
        pbox.append(&row);
    }
    {
        let l = load_sliders.clone();
        syncs.borrow_mut().push(Box::new(move |c| l(c)));
        let c0 = ui.cfg.borrow().clone();
        load_sliders(&c0);
    }

    pbox.append(&gtk4::Label::new(Some("Temas")));
    {
        let flow = gtk4::FlowBox::new();
        flow.set_selection_mode(gtk4::SelectionMode::None);
        flow.set_max_children_per_line(2);
        flow.set_min_children_per_line(2);
        flow.set_homogeneous(true);
        for (name, t) in THEMES {
            let b = gtk4::Button::with_label(name);
            let (ui2, syncs2) = (ui.clone(), syncs.clone());
            b.connect_clicked(move |_| {
                let snapshot = {
                    let mut c = ui2.cfg.borrow_mut();
                    c.bg_color = t[0].into();
                    c.key_color = t[1].into();
                    c.key_text_color = t[2].into();
                    c.accent_color = t[3].into();
                    c.clone()
                };
                for f in syncs2.borrow().iter() {
                    f(&snapshot);
                }
                restyle(&ui2);
            });
            flow.append(&b);
        }
        pbox.append(&flow);
    }

    pbox.append(&section("Apresentação"));
    type Setter = fn(&mut Config, f64);
    type Getter = fn(&Config) -> f64;
    let sliders: [(&str, f64, f64, f64, Getter, Setter); 4] = [
        ("Espaçamento das teclas", 0.0, 14.0, 1.0, |c| c.gap, |c, v| c.gap = v),
        ("Arredondamento", 0.0, 28.0, 1.0, |c| c.radius, |c, v| c.radius = v),
        ("Tamanho do texto", 0.6, 1.8, 0.05, |c| c.font_scale, |c, v| c.font_scale = v),
        ("Velocidade do touchpad", 0.5, 4.0, 0.1, |c| c.pad_speed, |c, v| c.pad_speed = v),
    ];
    for (label, min, max, step, get, set) in sliders {
        pbox.append(&gtk4::Label::new(Some(label)));
        let sc = gtk4::Scale::with_range(gtk4::Orientation::Horizontal, min, max, step);
        sc.set_value(get(&ui.cfg.borrow()));
        {
            let ui2 = ui.clone();
            sc.connect_value_changed(move |s| {
                if (get(&ui2.cfg.borrow()) - s.value()).abs() > 1e-9 {
                    set(&mut ui2.cfg.borrow_mut(), s.value());
                    restyle(&ui2);
                }
            });
        }
        let s2 = sc.clone();
        syncs.borrow_mut().push(Box::new(move |c| s2.set_value(get(c))));
        pbox.append(&sc);
    }
    type BGet = fn(&Config) -> bool;
    type BSet = fn(&mut Config, bool);
    let switches: [(&str, BGet, BSet); 5] = [
        ("Esconder ao sair do campo de texto", |c| c.auto_hide, |c, v| c.auto_hide = v),
        ("Símbolos de Shift/AltGr", |c| c.show_sub, |c, v| c.show_sub = v),
        ("Rótulos do layout do sistema", |c| c.follow_system_layout, |c, v| c.follow_system_layout = v),
        ("Toque = clique (touchpad)", |c| c.tap_to_click, |c, v| c.tap_to_click = v),
        ("Scroll natural", |c| c.natural_scroll, |c, v| c.natural_scroll = v),
    ];
    for (label, get, set) in switches {
        let row = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
        let l = gtk4::Label::new(Some(label));
        l.set_hexpand(true);
        l.set_halign(Align::Start);
        let sw = gtk4::Switch::new();
        sw.set_active(get(&ui.cfg.borrow()));
        {
            let ui2 = ui.clone();
            sw.connect_active_notify(move |s| {
                if get(&ui2.cfg.borrow()) != s.is_active() {
                    set(&mut ui2.cfg.borrow_mut(), s.is_active());
                    restyle(&ui2);
                }
            });
        }
        let s2 = sw.clone();
        syncs.borrow_mut().push(Box::new(move |c| s2.set_active(get(c))));
        row.append(&l);
        row.append(&sw);
        pbox.append(&row);
    }
    {
        let row = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
        let l = gtk4::Label::new(Some("Touchpad numa janela separada"));
        l.set_hexpand(true);
        l.set_halign(Align::Start);
        ui.pad_sw.set_active(ui.cfg.borrow().pad_window);
        {
            let ui2 = ui.clone();
            ui.pad_sw.connect_active_notify(move |s| {
                if ui2.cfg.borrow().pad_window != s.is_active() {
                    set_pad_window(&ui2, s.is_active());
                }
            });
        }
        row.append(&l);
        row.append(&ui.pad_sw);
        pbox.append(&row);
    }
    {
        let reset = gtk4::Button::with_label("Repor cores e apresentação");
        let (ui2, syncs2) = (ui.clone(), syncs.clone());
        reset.connect_clicked(move |_| {
            let snapshot = {
                let mut c = ui2.cfg.borrow_mut();
                c.reset_look();
                c.clone()
            };
            for f in syncs2.borrow().iter() {
                f(&snapshot);
            }
            restyle(&ui2);
        });
        pbox.append(&reset);
    }
    let hint = gtk4::Label::new(Some(&format!("Layouts próprios: {}", config::dir().display())));
    hint.add_css_class("hint");
    hint.set_wrap(true);
    pbox.append(&hint);
    let quit = gtk4::Button::with_label("Sair do programa");
    quit.set_tooltip_text(Some("Termina o processo; como teclado virtual do sistema só volta no próximo login"));
    {
        let app = app.clone();
        quit.connect_clicked(move |_| app.quit());
    }
    pbox.append(&quit);
    let scroll = gtk4::ScrolledWindow::new();
    scroll.set_child(Some(&pbox));
    scroll.set_propagate_natural_height(true);
    scroll.set_max_content_height(560);
    scroll.set_policy(gtk4::PolicyType::Never, gtk4::PolicyType::Automatic);
    pop.set_child(Some(&scroll));
    settings.set_popover(Some(&pop));
    *ui.size_scale.borrow_mut() = Some(size_scale.clone());

    {
        let ui = ui.clone();
        size_scale.connect_value_changed(move |s| {
            let v = s.value();
            if (v - ui.cfg.borrow().scale).abs() > 1e-6 {
                set_scale(&ui, v);
                ui.cfg.borrow().save();
            }
        });
    }
    {
        let ui = ui.clone();
        op_scale.connect_value_changed(move |s| {
            ui.cfg.borrow_mut().opacity = s.value();
            ui.window.set_opacity(s.value());
            if let Some(pw) = ui.padwin.borrow().as_ref() {
                pw.window.set_opacity(s.value());
            }
            ui.cfg.borrow().save();
        });
    }
    {
        let ui = ui.clone();
        minus.connect_clicked(move |_| {
            let s = ui.cfg.borrow().scale / 1.1;
            set_scale(&ui, s);
            ui.cfg.borrow().save();
        });
    }
    {
        let ui = ui.clone();
        plus.connect_clicked(move |_| {
            let s = ui.cfg.borrow().scale * 1.1;
            set_scale(&ui, s);
            ui.cfg.borrow().save();
        });
    }
    {
        let ui = ui.clone();
        ui.layout_btn.clone().connect_clicked(move |_| {
            let ids: Vec<&String> = ui.layouts.keys().collect();
            let cur = ui.cfg.borrow().layout.clone();
            let i = ids.iter().position(|k| **k == cur).map_or(0, |i| (i + 1) % ids.len());
            ui.cfg.borrow_mut().layout = ids[i].clone();
            ui.cfg.borrow().save();
            rebuild_keys(&ui);
        });
    }
    {
        let app = app.clone();
        let ui = ui.clone();
        let pin = pin.clone();
        close.connect_clicked(move |_| {
            if ui.im_active.get() || ui.tray_active.get() || pad_visible(&ui) {
                // teclado virtual do sistema (ninguém nos relança) ou touchpad separado ainda aberto:
                // só escondemos o teclado; o touchpad não é afectado
                ui.hide_gen.set(ui.hide_gen.get() + 1);
                pin.set_active(false); // actualiza `pinned` e grava
                release_all_mods(&ui);
                refresh_visuals(&ui);
                ui.window.set_visible(false);
            } else {
                app.quit();
            }
        });
    }

    {
        let ui = ui.clone();
        padbtn.connect_clicked(move |_| toggle_touchpad(&ui));
    }

    // mover a janela (margens da layer-surface)
    {
        let (ui1, ui2, ui3) = (ui.clone(), ui.clone(), ui.clone());
        attach_move(
            &handle,
            move || {
                let c = ui1.cfg.borrow();
                (c.x, c.y)
            },
            move |x, y| move_to(&ui2, x, y),
            move || ui3.cfg.borrow().save(),
        );
    }
    // redimensionar com o canto
    {
        let (ui1, ui2, ui3) = (ui.clone(), ui.clone(), ui.clone());
        attach_scale(
            &grip,
            move || (ui1.cfg.borrow().scale, f64::from(ui1.window.width().max(100))),
            move |s| set_scale(&ui2, s),
            move || ui3.cfg.borrow().save(),
        );
    }

    {
        let ui = ui.clone();
        pin.connect_toggled(move |b| {
            ui.cfg.borrow_mut().pinned = b.is_active();
            ui.cfg.borrow().save();
            if b.is_active() {
                ui.hide_gen.set(ui.hide_gen.get() + 1);
                show_ui(&ui);
            }
        });
    }

    apply_css(&ui);
    window.set_opacity(ui.cfg.borrow().opacity);
    let (x, y) = {
        let c = ui.cfg.borrow();
        (c.x, c.y)
    };
    move_to(&ui, x, y);
    rebuild_keys(&ui);
    if ui.cfg.borrow().pad_window {
        ensure_pad_window(&ui);
    }

    // ícone na bandeja do sistema
    if let Some(rx) = tray::start() {
        ui.tray_active.set(true);
        std::mem::forget(app.hold()); // a app continua viva com tudo escondido
        let (ui, app) = (ui.clone(), app.clone());
        glib::spawn_future_local(async move {
            while let Ok(cmd) = rx.recv().await {
                match cmd {
                    TrayCmd::ToggleAll => toggle_all(&ui),
                    TrayCmd::ToggleKeyboard => {
                        if ui.window.is_visible() {
                            release_all_mods(&ui);
                            refresh_visuals(&ui);
                            ui.window.set_visible(false);
                        } else {
                            ui.window.present();
                        }
                    }
                    TrayCmd::ToggleTouchpad => toggle_touchpad(&ui),
                    TrayCmd::Quit => app.quit(),
                }
            }
        });
    }

    // sincronizar o Caps Lock com o LED (se houver teclado físico), p.ex. quando é usado o físico
    {
        let ui = ui.clone();
        glib::timeout_add_local(Duration::from_millis(400), move || {
            if ui.caps_touched.get().elapsed() > Duration::from_millis(1000) {
                if let Some(led) = caps_led() {
                    if led != ui.caps.get() {
                        ui.caps.set(led);
                        refresh_visuals(&ui);
                    }
                }
            }
            glib::ControlFlow::Continue
        });
    }

    // rótulos das teclas conforme o layout de teclado do sistema
    {
        let rx = xkb::start();
        let ui = ui.clone();
        glib::spawn_future_local(async move {
            while let Ok(ev) = rx.recv().await {
                match ev {
                    XkbEvent::Keymap(layouts) => {
                        let names: Vec<_> = layouts.iter().map(|l| l.name.clone()).collect();
                        ui.layout_btn.set_tooltip_text(Some(&format!("Layout do sistema: {}", names.join(", "))));
                        *ui.sys_layouts.borrow_mut() = layouts;
                    }
                    XkbEvent::Group(g) => ui.sys_group.set(g),
                }
                refresh_visuals(&ui);
            }
        });
    }

    // mostrar/esconder conforme o foco em campos de texto (KWin: input-method v1)
    let events = if ui.cfg.borrow().auto_show { ime::start() } else { None };
    match events {
        Some(rx) => {
            ui.im_active.set(true);
            eprintln!("input-method disponível: o teclado mostra-se ao focar campos de texto");
            std::mem::forget(app.hold()); // a app continua viva com a janela escondida
            if ui.cfg.borrow().pinned {
                show_ui(&ui);
            }
            let ui = ui.clone();
            glib::spawn_future_local(async move {
                while let Ok(ev) = rx.recv().await {
                    handle_ime(&ui, ev);
                }
            });
        }
        None => show_ui(&ui),
    }

    let ui = ui.clone();
    Rc::new(move || toggle_all(&ui))
}

fn toggle_all(ui: &Rc<Ui>) {
    if ui.window.is_visible() || pad_visible(ui) {
        hide_everything(ui);
    } else {
        ui.hide_gen.set(ui.hide_gen.get() + 1);
        show_ui(ui);
    }
}

fn handle_ime(ui: &Rc<Ui>, ev: ImEvent) {
    ui.hide_gen.set(ui.hide_gen.get() + 1);
    match ev {
        ImEvent::Activate => show_ui(ui),
        ImEvent::Deactivate => {
            if ui.cfg.borrow().pinned || !ui.cfg.borrow().auto_hide {
                return;
            }
            // pequeno atraso: ao saltar entre campos chega deactivate seguido de activate
            let gen_now = ui.hide_gen.get();
            let ui = ui.clone();
            glib::timeout_add_local_once(Duration::from_millis(250), move || {
                if ui.hide_gen.get() == gen_now && !ui.cfg.borrow().pinned {
                    release_all_mods(&ui);
                    refresh_visuals(&ui);
                    hide_ui(&ui);
                }
            });
        }
    }
}

fn ui_pinned_default(cfg: &Config) -> bool {
    cfg.pinned
}

fn move_to(ui: &Ui, x: i32, y: i32) {
    let (mw, mh) = gdk::Display::default()
        .and_then(|d| d.monitors().item(0))
        .and_then(|m| m.downcast::<gdk::Monitor>().ok())
        .map_or((3000, 2000), |m| (m.geometry().width(), m.geometry().height()));
    let x = x.clamp(0, (mw - 80).max(0));
    let y = y.clamp(0, (mh - 40).max(0));
    {
        let mut c = ui.cfg.borrow_mut();
        c.x = x;
        c.y = y;
    }
    ui.window.set_margin(Edge::Left, x);
    ui.window.set_margin(Edge::Top, y);
}

fn set_scale(ui: &Rc<Ui>, s: f64) {
    let s = s.clamp(MIN_SCALE, MAX_SCALE);
    ui.cfg.borrow_mut().scale = s;
    if let Some(sc) = ui.size_scale.borrow().as_ref() {
        if (sc.value() - s).abs() > 1e-6 {
            sc.set_value(s);
        }
    }
    apply_css(ui);
    place_keys(ui);
}

/// Lê o LED de Caps Lock de qualquer teclado físico (`None` se não existir nenhum).
fn caps_led() -> Option<bool> {
    let mut found = None;
    for e in std::fs::read_dir("/sys/class/leds").ok()?.flatten() {
        if e.file_name().to_string_lossy().ends_with("::capslock") {
            if let Ok(v) = std::fs::read_to_string(e.path().join("brightness")) {
                let on = v.trim() != "0";
                found = Some(found.unwrap_or(false) || on);
            }
        }
    }
    found
}

fn field_of<'a>(t: &'a [(&str, fn(&mut Config) -> &mut String); 4], i: usize) -> fn(&mut Config) -> &mut String {
    t[i].1
}

fn section(text: &str) -> gtk4::Label {
    let l = gtk4::Label::new(Some(text));
    l.add_css_class("section");
    l.set_halign(Align::Start);
    l.set_margin_top(8);
    l
}

/// Aplica alterações de aparência e grava.
fn restyle(ui: &Rc<Ui>) {
    apply_css(ui);
    place_keys(ui);
    refresh_visuals(ui);
    ui.cfg.borrow().save();
}

fn apply_css(ui: &Ui) {
    let c = ui.cfg.borrow();
    let fs = (UNIT * c.scale * 0.30 * c.font_scale).max(6.0);
    let css = format!(
        "window {{ background: transparent; }}
         .root {{ background: {bg}; border-radius: {r}px; padding: {p}px; font-family: {font}; }}
         .bar {{ padding: 0 0 {p}px 0; }}
         .handle {{ color: {fg}; opacity: .7; padding: 4px 10px; font-size: {bfs}px; }}
         .barbtn {{ min-width: 0; min-height: 0; padding: 4px 12px; font-size: {bfs}px; background: {key}; color: {fg}; border: none; box-shadow: none; }}
         .key {{ background: {key}; color: {fg}; border-radius: {kr}px; font-size: {fs}px; }}
         .key.pressed {{ background: {acc}; color: #11111b; }}
         .key.mod-once {{ background: {acc}; color: #11111b; }}
         .key.mod-locked {{ background: {acc}; color: #11111b; box-shadow: inset 0 -4px 0 #f9e2af; }}
         .sub {{ font-size: {sfs}px; opacity: .65; margin: 2px 5px; }}
         .pad {{ background: {key}; border-radius: {kr}px; border: 1px solid {acc}; }}
         .pad-vscroll, .pad-hscroll {{ background: {bg}; border-style: dashed; }}
         .section {{ font-weight: bold; }}
         .hint {{ font-size: 11px; opacity: .6; }}",
        bg = c.bg_color,
        key = c.key_color,
        fg = c.key_text_color,
        acc = c.accent_color,
        font = c.font,
        r = (c.radius * 1.4 * c.scale).max(2.0),
        p = (8.0 * c.scale).max(4.0),
        kr = (c.radius * c.scale).max(0.0),
        fs = fs,
        sfs = (fs * 0.6).max(6.0),
        bfs = (14.0 * c.scale.clamp(0.8, 1.6)),
    );
    ui.css.load_from_string(&css);
}

fn rebuild_keys(ui: &Rc<Ui>) {
    while let Some(ch) = ui.fixed.first_child() {
        ui.fixed.remove(&ch);
    }
    // largar modificadores presos de um layout anterior
    release_all_mods(ui);
    ui.keys.borrow_mut().clear();
    ui.pads.borrow_mut().clear();

    let id = {
        let mut c = ui.cfg.borrow_mut();
        if !ui.layouts.contains_key(&c.layout) {
            c.layout = ui.layouts.keys().next().cloned().unwrap_or_default();
        }
        c.layout.clone()
    };
    let layout = &ui.layouts[&id];
    ui.layout_btn.set_label(&layout.name);
    ui.layout_lbl.set_text(&layout.name);

    let detached = ui.cfg.borrow().pad_window;
    let (mut mw, mut mh) = (1.0f64, 1.0f64);
    for def in &layout.keys {
        if detached && is_pad_key(def) {
            continue;
        }
        let kw = make_key(ui, def);
        ui.fixed.put(&kw.widget, 0.0, 0.0);
        mw = mw.max(def.x + def.w);
        mh = mh.max(def.y + def.h);
        ui.keys.borrow_mut().push(kw);
    }
    if !detached {
        for pd in &layout.pads {
            let w = build_pad(ui, pd);
            ui.fixed.put(&w, 0.0, 0.0);
            mw = mw.max(pd.x + pd.w);
            mh = mh.max(pd.y + pd.h);
            ui.pads.borrow_mut().push((pd.clone(), w));
        }
    }
    ui.main_dims.set((mw, mh));
    place_keys(ui);
    refresh_visuals(ui);
}

/// Uma layer-surface mantém o tamanho antigo ao encolher o conteúdo; pedir o tamanho mínimo força a atualização.
fn shrink_to_content(window: &gtk4::ApplicationWindow) {
    window.set_default_size(1, 1);
    window.queue_resize();
}

fn is_pad_key(d: &KeyDef) -> bool {
    d.combo.is_empty() && d.key.starts_with("BTN_")
}

fn make_key(ui: &Rc<Ui>, def: &KeyDef) -> Rc<KeyWidget> {
    let widget = gtk4::Overlay::new();
    widget.add_css_class("key");
    let main = gtk4::Label::new(Some(&def.label));
    main.set_halign(Align::Center);
    main.set_valign(Align::Center);
    let sub_shift = gtk4::Label::new(def.shift.as_deref());
    sub_shift.add_css_class("sub");
    sub_shift.set_halign(Align::Start);
    sub_shift.set_valign(Align::Start);
    let sub_altgr = gtk4::Label::new(def.altgr.as_deref());
    sub_altgr.add_css_class("sub");
    sub_altgr.set_halign(Align::End);
    sub_altgr.set_valign(Align::End);
    widget.set_child(Some(&main));
    widget.add_overlay(&sub_shift);
    widget.add_overlay(&sub_altgr);
    // sem estes, os rótulos "comem" o toque
    for l in [&main, &sub_shift, &sub_altgr] {
        l.set_can_target(false);
    }

    let kw = Rc::new(KeyWidget { def: def.clone(), widget: widget.clone(), main, sub_shift, sub_altgr, down: Cell::new(false) });

    let g = gtk4::GestureClick::new();
    g.set_button(0); // qualquer botão / toque
    {
        let (ui, kw) = (ui.clone(), kw.clone());
        g.connect_pressed(move |_, _, _, _| press(&ui, &kw));
    }
    {
        let (ui, kw) = (ui.clone(), kw.clone());
        g.connect_released(move |_, _, _, _| release(&ui, &kw));
    }
    {
        let (ui, kw) = (ui.clone(), kw.clone());
        g.connect_cancel(move |_, _| release(&ui, &kw));
    }
    {
        let (ui, kw) = (ui.clone(), kw.clone());
        g.connect_stopped(move |_| release(&ui, &kw));
    }
    widget.add_controller(g);
    kw
}

/// Posiciona teclas e pads num `Fixed` (unidades de layout -> píxeis).
fn place_group(
    fixed: &gtk4::Fixed,
    keys: &[Rc<KeyWidget>],
    pads: &[(PadDef, gtk4::Box)],
    dims: (f64, f64),
    scale: f64,
    gap_cfg: f64,
) {
    let u = UNIT * scale;
    let gap = gap_cfg * scale;
    for kw in keys {
        let d = &kw.def;
        kw.widget.set_size_request((d.w * u - gap).round() as i32, (d.h * u - gap).round() as i32);
        fixed.move_(&kw.widget, d.x * u, d.y * u);
    }
    for (d, w) in pads {
        w.set_size_request((d.w * u - gap).round() as i32, (d.h * u - gap).round() as i32);
        fixed.move_(w, d.x * u, d.y * u);
    }
    fixed.set_size_request((dims.0 * u - gap).round() as i32, (dims.1 * u - gap).round() as i32);
}

fn place_keys(ui: &Ui) {
    let (scale, gap) = {
        let c = ui.cfg.borrow();
        (c.scale, c.gap)
    };
    place_group(&ui.fixed, &ui.keys.borrow(), &ui.pads.borrow(), ui.main_dims.get(), scale, gap);
    shrink_to_content(&ui.window);
}

fn press(ui: &Rc<Ui>, kw: &KeyWidget) {
    if kw.down.replace(true) {
        return;
    }
    kw.widget.add_css_class("pressed");
    if let Some(code) = kw.def.modifier() {
        let mut mods = ui.mods.borrow_mut();
        let st = mods.get(&code).copied().unwrap_or(ModState::Off);
        let next = match st {
            ModState::Off => ModState::Once,
            ModState::Once => ModState::Locked,
            ModState::Locked => ModState::Off,
        };
        mods.insert(code, next);
        ui.vk.borrow_mut().send(code, next != ModState::Off);
        drop(mods);
        refresh_visuals(ui);
    } else {
        let codes = kw.def.codes();
        {
            let mut vk = ui.vk.borrow_mut();
            let mut mouse = ui.mouse.borrow_mut();
            for c in &codes {
                match mouse.as_mut() {
                    Some(m) if is_mouse_button(*c) => m.button(*c, true),
                    _ if is_mouse_button(*c) => {}
                    _ => vk.send(*c, true),
                }
            }
        }
        if codes.contains(&KeyCode::KEY_CAPSLOCK) {
            ui.caps.set(!ui.caps.get());
            ui.caps_touched.set(Instant::now());
            refresh_visuals(ui);
        }
    }
}

fn release(ui: &Rc<Ui>, kw: &KeyWidget) {
    if !kw.down.replace(false) {
        return;
    }
    kw.widget.remove_css_class("pressed");
    if kw.def.modifier().is_some() {
        return;
    }
    {
        let mut vk = ui.vk.borrow_mut();
        let mut mouse = ui.mouse.borrow_mut();
        for c in kw.def.codes().into_iter().rev() {
            match mouse.as_mut() {
                Some(m) if is_mouse_button(c) => m.button(c, false),
                _ if is_mouse_button(c) => {}
                _ => vk.send(c, false),
            }
        }
    }
    release_once_mods(ui);
}

/// Modificadores de toque único valem só para a acção seguinte (tecla ou clique).
fn release_once_mods(ui: &Rc<Ui>) {
    let once: Vec<KeyCode> =
        ui.mods.borrow().iter().filter(|(_, s)| **s == ModState::Once).map(|(k, _)| *k).collect();
    if !once.is_empty() {
        let mut vk = ui.vk.borrow_mut();
        let mut mods = ui.mods.borrow_mut();
        for k in once {
            vk.send(k, false);
            mods.insert(k, ModState::Off);
        }
        drop(mods);
        drop(vk);
        refresh_visuals(ui);
    }
}

fn release_all_mods(ui: &Ui) {
    let mut vk = ui.vk.borrow_mut();
    for (k, s) in ui.mods.borrow_mut().drain() {
        if s != ModState::Off {
            vk.send(k, false);
        }
    }
}

/// Rótulo, Shift e AltGr de uma tecla: os do layout do sistema, se forem conhecidos
/// e a opção estiver ligada; senão os do ficheiro do layout.
fn key_labels(ui: &Ui, d: &KeyDef) -> (String, Option<String>, Option<String>) {
    if ui.cfg.borrow().follow_system_layout && d.combo.is_empty() {
        let sys = ui.sys_layouts.borrow();
        let code = KeyCode::from_str(&d.key).ok().map(|k| k.code());
        let found = sys
            .get(ui.sys_group.get())
            .or_else(|| sys.first())
            .and_then(|l| l.keys.get(&code?));
        if let Some(k) = found {
            return (k.base.clone(), k.shift.clone(), k.altgr.clone());
        }
    }
    (d.label.clone(), d.shift.clone(), d.altgr.clone())
}

fn refresh_visuals(ui: &Ui) {
    let mods = ui.mods.borrow();
    let on = |a: KeyCode, b: KeyCode| {
        mods.get(&a).is_some_and(|s| *s != ModState::Off) || mods.get(&b).is_some_and(|s| *s != ModState::Off)
    };
    let shift = on(KeyCode::KEY_LEFTSHIFT, KeyCode::KEY_RIGHTSHIFT);
    let altgr = mods.get(&KeyCode::KEY_RIGHTALT).is_some_and(|s| *s != ModState::Off);
    for kw in ui.keys.borrow().iter() {
        let d = &kw.def;
        let (label, shift_lbl, altgr_lbl) = key_labels(ui, d);
        let is_letter = shift_lbl.is_none() && {
            let mut ch = label.chars();
            matches!((ch.next(), ch.next()), (Some(c), None) if c.is_alphabetic())
        };
        let text = match (altgr, shift) {
            (true, _) if altgr_lbl.is_some() => altgr_lbl.clone().unwrap(),
            (false, true) if shift_lbl.is_some() => shift_lbl.clone().unwrap(),
            _ if is_letter && (shift != ui.caps.get()) => label.to_uppercase(),
            _ if is_letter => label.to_lowercase(),
            _ => label.clone(),
        };
        kw.main.set_text(&text);
        kw.sub_shift.set_text(shift_lbl.as_deref().unwrap_or(""));
        kw.sub_altgr.set_text(altgr_lbl.as_deref().unwrap_or(""));
        let any = shift || altgr;
        let show_sub = ui.cfg.borrow().show_sub;
        kw.sub_shift.set_visible(show_sub && shift_lbl.is_some() && !any);
        kw.sub_altgr.set_visible(show_sub && altgr_lbl.is_some() && !any);
        kw.widget.remove_css_class("mod-once");
        kw.widget.remove_css_class("mod-locked");
        if d.combo.is_empty() && d.key == "KEY_CAPSLOCK" && ui.caps.get() {
            kw.widget.add_css_class("mod-locked");
        }
        if let Some(code) = d.modifier() {
            match mods.get(&code).copied().unwrap_or(ModState::Off) {
                ModState::Once => kw.widget.add_css_class("mod-once"),
                ModState::Locked => kw.widget.add_css_class("mod-locked"),
                ModState::Off => {}
            }
        }
    }
}

// ---------- touchpad ----------

const TAP_MAX: Duration = Duration::from_millis(250);
const TAP_DRAG_WINDOW: Duration = Duration::from_millis(300);
const TAP_SLOP: f64 = 8.0;
const SCROLL_STEP: f64 = 22.0; // px de arrasto por "clique" da roda

fn build_pad(ui: &Rc<Ui>, def: &PadDef) -> gtk4::Box {
    let b = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
    b.add_css_class("pad");
    b.add_css_class(&format!("pad-{}", def.kind));
    let drag = gtk4::GestureDrag::new();
    drag.set_button(0);
    match def.kind.as_str() {
        "touchpad" => {
            let hint = gtk4::Label::new(Some("touchpad"));
            hint.add_css_class("sub");
            hint.set_vexpand(true);
            hint.set_can_target(false);
            b.append(&hint);
            attach_touchpad(ui, &drag);
        }
        "vscroll" => attach_scroll(ui, &drag, true),
        "hscroll" => attach_scroll(ui, &drag, false),
        other => eprintln!("pad desconhecido: {other}"),
    }
    b.add_controller(drag);
    b
}

fn attach_touchpad(ui: &Rc<Ui>, drag: &gtk4::GestureDrag) {
    #[derive(Default)]
    struct Pad {
        last: (f64, f64),
        frac: (f64, f64),
        moved: f64,
        start: Option<Instant>,
        last_tap: Option<Instant>,
        dragging: bool,
    }
    let st = Rc::new(RefCell::new(Pad::default()));
    {
        let (ui, st) = (ui.clone(), st.clone());
        drag.connect_drag_begin(move |_, _, _| {
            let mut p = st.borrow_mut();
            p.last = (0.0, 0.0);
            p.frac = (0.0, 0.0);
            p.moved = 0.0;
            p.start = Some(Instant::now());
            // toque seguido de arrastar: mantém o botão esquerdo premido
            if ui.cfg.borrow().tap_to_click && p.last_tap.is_some_and(|t| t.elapsed() < TAP_DRAG_WINDOW) {
                if let Some(m) = ui.mouse.borrow_mut().as_mut() {
                    m.button(KeyCode::BTN_LEFT, true);
                    p.dragging = true;
                }
            }
        });
    }
    {
        let (ui, st) = (ui.clone(), st.clone());
        drag.connect_drag_update(move |_, ox, oy| {
            let mut p = st.borrow_mut();
            let (dx, dy) = (ox - p.last.0, oy - p.last.1);
            p.last = (ox, oy);
            p.moved = p.moved.max(ox.abs().max(oy.abs()));
            let speed = ui.cfg.borrow().pad_speed;
            p.frac.0 += dx * speed;
            p.frac.1 += dy * speed;
            let (ix, iy) = (p.frac.0.trunc(), p.frac.1.trunc());
            p.frac.0 -= ix;
            p.frac.1 -= iy;
            if let Some(m) = ui.mouse.borrow_mut().as_mut() {
                m.motion(ix as i32, iy as i32);
            }
        });
    }
    {
        let (ui, st) = (ui.clone(), st.clone());
        drag.connect_drag_end(move |_, _, _| {
            let mut p = st.borrow_mut();
            let was_drag = std::mem::take(&mut p.dragging);
            let quick = p.start.is_some_and(|t| t.elapsed() < TAP_MAX) && p.moved < TAP_SLOP;
            let tap = ui.cfg.borrow().tap_to_click && quick;
            if let Some(m) = ui.mouse.borrow_mut().as_mut() {
                if was_drag {
                    m.button(KeyCode::BTN_LEFT, false);
                } else if tap {
                    m.button(KeyCode::BTN_LEFT, true);
                    m.button(KeyCode::BTN_LEFT, false);
                }
            }
            p.last_tap = (tap && !was_drag).then(Instant::now);
            drop(p);
            if tap || was_drag {
                release_once_mods(&ui);
            }
        });
    }
}

fn attach_scroll(ui: &Rc<Ui>, drag: &gtk4::GestureDrag, vertical: bool) {
    let acc = Rc::new(Cell::new((0.0f64, 0.0f64))); // (último offset, resto)
    {
        let acc = acc.clone();
        drag.connect_drag_begin(move |_, _, _| acc.set((0.0, 0.0)));
    }
    let ui = ui.clone();
    drag.connect_drag_update(move |_, ox, oy| {
        let (last, rest) = acc.get();
        let cur = if vertical { oy } else { ox };
        let total = rest + (cur - last);
        let steps = (total / SCROLL_STEP).trunc();
        acc.set((cur, total - steps * SCROLL_STEP));
        if steps == 0.0 {
            return;
        }
        let natural = ui.cfg.borrow().natural_scroll;
        // tradicional: arrastar para baixo/direita desce/avança o conteúdo
        let dir = if natural { 1.0 } else { -1.0 };
        let n = (steps * dir) as i32;
        if let Some(m) = ui.mouse.borrow_mut().as_mut() {
            if vertical {
                m.scroll(n, 0);
            } else {
                m.scroll(0, -n);
            }
        }
    });
}

// ---------- touchpad em janela separada ----------

fn show_ui(ui: &Rc<Ui>) {
    ui.window.present();
    if ui.cfg.borrow().pad_window {
        ensure_pad_window(ui).window.present();
    }
}

fn hide_ui(ui: &Rc<Ui>) {
    ui.window.set_visible(false);
    if let Some(pw) = ui.padwin.borrow().as_ref() {
        pw.window.set_visible(false);
    }
}

/// Liga/desliga a janela separada do touchpad; o teclado larga (ou volta a ter) a sua parte de touchpad.
fn set_pad_window(ui: &Rc<Ui>, on: bool) {
    ui.cfg.borrow_mut().pad_window = on;
    ui.cfg.borrow().save();
    if ui.pad_sw.is_active() != on {
        ui.pad_sw.set_active(on);
    }
    if on {
        let pw = ensure_pad_window(ui);
        if ui.window.is_visible() {
            pw.window.present();
        }
    } else if let Some(pw) = ui.padwin.borrow().as_ref() {
        pw.window.set_visible(false);
    }
    rebuild_keys(ui);
}

fn clamp_to_monitor(x: i32, y: i32) -> (i32, i32) {
    let (mw, mh) = gdk::Display::default()
        .and_then(|d| d.monitors().item(0))
        .and_then(|m| m.downcast::<gdk::Monitor>().ok())
        .map_or((3000, 2000), |m| (m.geometry().width(), m.geometry().height()));
    (x.clamp(0, (mw - 80).max(0)), y.clamp(0, (mh - 40).max(0)))
}

fn move_pad(ui: &Ui, pw: &PadWin, x: i32, y: i32) {
    let (x, y) = clamp_to_monitor(x, y);
    {
        let mut c = ui.cfg.borrow_mut();
        c.pad_x = x;
        c.pad_y = y;
    }
    pw.window.set_margin(Edge::Left, x);
    pw.window.set_margin(Edge::Top, y);
}

fn set_pad_scale(ui: &Ui, pw: &PadWin, s: f64) {
    ui.cfg.borrow_mut().pad_scale = s.clamp(0.6, MAX_SCALE);
    place_pad_window(ui, pw);
}

fn place_pad_window(ui: &Ui, pw: &PadWin) {
    let (scale, gap) = {
        let c = ui.cfg.borrow();
        (c.pad_scale, c.gap)
    };
    let dims = (ui.pad_layout.width, ui.pad_layout.height);
    place_group(&pw.fixed, &pw.keys.borrow(), &pw.pads.borrow(), dims, scale, gap);
    shrink_to_content(&pw.window);
}

fn rebuild_pad_window(ui: &Rc<Ui>, pw: &PadWin) {
    while let Some(ch) = pw.fixed.first_child() {
        pw.fixed.remove(&ch);
    }
    pw.keys.borrow_mut().clear();
    pw.pads.borrow_mut().clear();
    for def in &ui.pad_layout.keys {
        let kw = make_key(ui, def);
        pw.fixed.put(&kw.widget, 0.0, 0.0);
        pw.keys.borrow_mut().push(kw);
    }
    for pd in &ui.pad_layout.pads {
        let w = build_pad(ui, pd);
        pw.fixed.put(&w, 0.0, 0.0);
        pw.pads.borrow_mut().push((pd.clone(), w));
    }
    place_pad_window(ui, pw);
}

fn ensure_pad_window(ui: &Rc<Ui>) -> Rc<PadWin> {
    if let Some(pw) = ui.padwin.borrow().as_ref() {
        return pw.clone();
    }
    let window = gtk4::ApplicationWindow::builder().application(&ui.app).decorated(false).build();
    window.init_layer_shell();
    window.set_namespace(Some("linuxkeyboard-touchpad"));
    window.set_layer(Layer::Overlay);
    window.set_keyboard_mode(KeyboardMode::None);
    window.set_anchor(Edge::Top, true);
    window.set_anchor(Edge::Left, true);
    window.set_opacity(ui.cfg.borrow().opacity);

    let root = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
    root.add_css_class("root");
    let bar = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
    bar.add_css_class("bar");
    let fixed = gtk4::Fixed::new();
    root.append(&bar);
    root.append(&fixed);
    window.set_child(Some(&root));

    let handle = gtk4::Label::new(Some("⠿"));
    handle.add_css_class("handle");
    handle.set_hexpand(true);
    handle.set_halign(Align::Fill);
    let minus = gtk4::Button::with_label("−");
    let plus = gtk4::Button::with_label("+");
    let grip = gtk4::Label::new(Some("⤡"));
    grip.add_css_class("handle");
    let kbd = gtk4::Button::with_label("⌨");
    kbd.set_tooltip_text(Some("Mostrar/esconder o teclado"));
    let hide = gtk4::Button::with_label("✕");
    hide.set_tooltip_text(Some("Esconder o touchpad"));
    let attach = gtk4::Button::with_label("⇱");
    attach.set_tooltip_text(Some("Juntar ao teclado"));
    for b in [&kbd, &minus, &plus, &attach, &hide] {
        b.add_css_class("barbtn");
    }
    // Os botões vão para um popover: uma barra larga impedia a janela de encolher com o touchpad.
    let menu = gtk4::MenuButton::new();
    menu.set_label("⋯");
    menu.add_css_class("barbtn");
    let pop = gtk4::Popover::new();
    pop.set_autohide(false); // sem foco de teclado o compositor desfaria o grab
    let prow = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
    for b in [&kbd, &minus, &plus, &attach, &hide] {
        prow.append(b);
    }
    pop.set_child(Some(&prow));
    menu.set_popover(Some(&pop));
    bar.append(&handle);
    bar.append(&menu);
    bar.append(&grip);

    let pw = Rc::new(PadWin { window: window.clone(), fixed, keys: RefCell::new(vec![]), pads: RefCell::new(vec![]) });

    // posição inicial: ao lado do teclado
    {
        let (x, y) = {
            let c = ui.cfg.borrow();
            (c.pad_x, c.pad_y)
        };
        let (x, y) = if x < 0 || y < 0 {
            let c = ui.cfg.borrow();
            let kb_w = (ui.main_dims.get().0 * UNIT * c.scale).round() as i32 + (24.0 * c.scale) as i32;
            (c.x + kb_w, c.y)
        } else {
            (x, y)
        };
        move_pad(ui, &pw, x, y);
    }

    {
        let (ui, pw) = (ui.clone(), pw.clone());
        minus.connect_clicked(move |_| {
            let s = ui.cfg.borrow().pad_scale / 1.1;
            set_pad_scale(&ui, &pw, s);
            ui.cfg.borrow().save();
        });
    }
    {
        let (ui, pw) = (ui.clone(), pw.clone());
        plus.connect_clicked(move |_| {
            let s = ui.cfg.borrow().pad_scale * 1.1;
            set_pad_scale(&ui, &pw, s);
            ui.cfg.borrow().save();
        });
    }
    {
        let ui = ui.clone();
        attach.connect_clicked(move |_| {
            set_pad_window(&ui, false);
            ui.window.present(); // o teclado pode estar escondido: garante que algo fica visível
        });
    }
    {
        let (ui, pw) = (ui.clone(), pw.clone());
        hide.connect_clicked(move |_| {
            // se não houver mais nada visível e ninguém nos relança, fechar o programa
            if ui.im_active.get() || ui.tray_active.get() || ui.window.is_visible() {
                pw.window.set_visible(false);
            } else {
                ui.app.quit();
            }
        });
    }
    {
        let ui = ui.clone();
        kbd.connect_clicked(move |_| {
            if ui.window.is_visible() {
                release_all_mods(&ui);
                refresh_visuals(&ui);
                ui.window.set_visible(false);
            } else {
                ui.window.present();
            }
        });
    }
    // mover
    {
        let (ui1, ui2, ui3, pw2) = (ui.clone(), ui.clone(), ui.clone(), pw.clone());
        attach_move(
            &handle,
            move || {
                let c = ui1.cfg.borrow();
                (c.pad_x, c.pad_y)
            },
            move |x, y| move_pad(&ui2, &pw2, x, y),
            move || ui3.cfg.borrow().save(),
        );
    }
    // redimensionar
    {
        let (ui1, ui2, ui3, pw1, pw2) = (ui.clone(), ui.clone(), ui.clone(), pw.clone(), pw.clone());
        attach_scale(
            &grip,
            move || (ui1.cfg.borrow().pad_scale, f64::from(pw1.window.width().max(100))),
            move |s| set_pad_scale(&ui2, &pw2, s),
            move || ui3.cfg.borrow().save(),
        );
    }

    rebuild_pad_window(ui, &pw);
    *ui.padwin.borrow_mut() = Some(pw.clone());
    pw
}

fn pad_visible(ui: &Ui) -> bool {
    ui.cfg.borrow().pad_window && ui.padwin.borrow().as_ref().is_some_and(|pw| pw.window.is_visible())
}

/// Botão do teclado: abre o touchpad (numa janela própria) ou esconde-o.
fn toggle_touchpad(ui: &Rc<Ui>) {
    if !ui.cfg.borrow().pad_window {
        set_pad_window(ui, true);
        ensure_pad_window(ui).window.present();
    } else if pad_visible(ui) {
        if let Some(pw) = ui.padwin.borrow().as_ref() {
            pw.window.set_visible(false);
        }
    } else {
        ensure_pad_window(ui).window.present();
    }
}

fn hide_everything(ui: &Rc<Ui>) {
    ui.hide_gen.set(ui.hide_gen.get() + 1);
    release_all_mods(ui);
    refresh_visuals(ui);
    hide_ui(ui);
}
