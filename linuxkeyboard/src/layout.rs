use evdev::KeyCode;
use serde::Deserialize;
use std::collections::BTreeMap;
use std::path::Path;
use std::str::FromStr;

#[derive(Deserialize, Clone, Debug)]
pub struct KeyDef {
    /// Nome evdev, ex.: "KEY_A". Ignorado se existir `combo`.
    #[serde(default)]
    pub key: String,
    /// Atalho/macro: lista de teclas premidas em conjunto, ex.: ["KEY_LEFTCTRL","KEY_C"].
    #[serde(default)]
    pub combo: Vec<String>,
    #[serde(rename = "l", default)]
    pub label: String,
    /// Texto com Shift activo.
    #[serde(rename = "s")]
    pub shift: Option<String>,
    /// Texto com AltGr activo.
    #[serde(rename = "a")]
    pub altgr: Option<String>,
    pub x: f64,
    pub y: f64,
    #[serde(default = "one")]
    pub w: f64,
    #[serde(default = "one")]
    pub h: f64,
}

fn one() -> f64 {
    1.0
}

impl KeyDef {
    pub fn codes(&self) -> Vec<KeyCode> {
        let names: Vec<&str> = if self.combo.is_empty() {
            vec![self.key.as_str()]
        } else {
            self.combo.iter().map(String::as_str).collect()
        };
        names
            .into_iter()
            .filter_map(|n| match KeyCode::from_str(n) {
                Ok(k) => Some(k),
                Err(_) => {
                    eprintln!("tecla desconhecida: {n:?}");
                    None
                }
            })
            .collect()
    }

    pub fn modifier(&self) -> Option<KeyCode> {
        if !self.combo.is_empty() {
            return None;
        }
        let k = KeyCode::from_str(&self.key).ok()?;
        [
            KeyCode::KEY_LEFTSHIFT, KeyCode::KEY_RIGHTSHIFT, KeyCode::KEY_LEFTCTRL,
            KeyCode::KEY_RIGHTCTRL, KeyCode::KEY_LEFTALT, KeyCode::KEY_RIGHTALT,
            KeyCode::KEY_LEFTMETA, KeyCode::KEY_RIGHTMETA,
        ]
        .contains(&k)
        .then_some(k)
    }
}

#[derive(Deserialize, Clone, Debug)]
pub struct PadDef {
    /// "touchpad", "vscroll" ou "hscroll"
    pub kind: String,
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

#[derive(Deserialize, Clone, Debug)]
pub struct Layout {
    pub name: String,
    pub width: f64,
    pub height: f64,
    pub keys: Vec<KeyDef>,
    #[serde(default)]
    pub pads: Vec<PadDef>,
}

const BUILTIN: &[(&str, &str)] = &[
    ("pt", include_str!("../layouts/pt.json")),
    ("pt-compact", include_str!("../layouts/pt-compact.json")),
    ("pt-touchpad", include_str!("../layouts/pt-touchpad.json")),
    ("numpad", include_str!("../layouts/numpad.json")),
];

/// Layout do touchpad quando está numa janela própria.
pub fn touchpad_layout(user_dir: &Path) -> Layout {
    std::fs::read_to_string(user_dir.join("touchpad.json"))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_else(|| serde_json::from_str(include_str!("../layouts/touchpad.json")).expect("touchpad embutido inválido"))
}

/// Layouts embutidos + os de `~/.config/linuxkeyboard/layouts/*.json` (estes substituem os embutidos com o mesmo id).
pub fn load_all(user_dir: &Path) -> BTreeMap<String, Layout> {
    let mut map = BTreeMap::new();
    for (id, src) in BUILTIN {
        map.insert(id.to_string(), serde_json::from_str(src).expect("layout embutido inválido"));
    }
    if let Ok(rd) = std::fs::read_dir(user_dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.extension().is_some_and(|x| x == "json") {
                let id = p.file_stem().unwrap().to_string_lossy().to_string();
                if id == "touchpad" {
                    continue;
                }
                match std::fs::read_to_string(&p).map(|s| serde_json::from_str::<Layout>(&s)) {
                    Ok(Ok(l)) => {
                        map.insert(id, l);
                    }
                    Ok(Err(err)) => eprintln!("layout {p:?} inválido: {err}"),
                    Err(err) => eprintln!("não consegui ler {p:?}: {err}"),
                }
            }
        }
    }
    map
}
