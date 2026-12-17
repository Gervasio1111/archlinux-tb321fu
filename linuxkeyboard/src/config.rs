use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(default)]
pub struct Config {
    pub layout: String,
    /// Factor de escala (1.0 = tecla de 56 px).
    pub scale: f64,
    pub opacity: f64,
    /// Posição da janela (margem ao canto superior esquerdo).
    pub x: i32,
    pub y: i32,
    pub bg_color: String,
    pub key_color: String,
    pub key_text_color: String,
    pub accent_color: String,
    pub font: String,
    /// Espaçamento entre teclas (px a escala 1.0).
    pub gap: f64,
    /// Arredondamento das teclas (px a escala 1.0).
    pub radius: f64,
    /// Multiplicador do tamanho do texto das teclas.
    pub font_scale: f64,
    /// Mostrar os símbolos pequenos de Shift/AltGr.
    pub show_sub: bool,
    /// Touchpad numa janela separada (o teclado deixa de o mostrar).
    pub pad_window: bool,
    pub pad_scale: f64,
    /// Posição da janela do touchpad (-1 = ainda não definida).
    pub pad_x: i32,
    pub pad_y: i32,
    /// Velocidade do touchpad.
    pub pad_speed: f64,
    /// Scroll "natural" (arrastar para cima desce o conteúdo).
    pub natural_scroll: bool,
    /// Toque curto = clique.
    pub tap_to_click: bool,
    /// Mostrar/esconder sozinho conforme o foco em campos de texto (se o compositor suportar).
    pub auto_show: bool,
    /// Esconder sozinho quando o campo de texto perde o foco (desligado: só o ✕ esconde).
    pub auto_hide: bool,
    /// Fixo: nunca se esconde sozinho.
    pub pinned: bool,
    /// Rótulos das teclas conforme o layout de teclado do sistema (pt, us…), em vez dos do ficheiro do layout.
    pub follow_system_layout: bool,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            layout: "pt".into(),
            scale: 1.0,
            opacity: 0.95,
            x: 200,
            y: 300,
            bg_color: "#1e1e2e".into(),
            key_color: "#313244".into(),
            key_text_color: "#cdd6f4".into(),
            accent_color: "#89b4fa".into(),
            font: "sans".into(),
            gap: 4.0,
            radius: 8.0,
            font_scale: 1.0,
            show_sub: true,
            pad_window: false,
            pad_scale: 1.5,
            pad_x: -1,
            pad_y: -1,
            pad_speed: 1.6,
            natural_scroll: false,
            tap_to_click: true,
            auto_show: true,
            auto_hide: false,
            pinned: false,
            follow_system_layout: true,
        }
    }
}

pub fn dir() -> PathBuf {
    dirs::config_dir().unwrap_or_else(|| PathBuf::from(".")).join("linuxkeyboard")
}

pub const THEMES: &[(&str, [&str; 4])] = &[
    // nome, [fundo, teclas, texto, destaque]
    ("Escuro (Catppuccin)", ["#1e1e2e", "#313244", "#cdd6f4", "#89b4fa"]),
    ("Preto", ["#000000", "#1c1c1c", "#f2f2f2", "#ff9f0a"]),
    ("Claro", ["#e6e9ef", "#ffffff", "#4c4f69", "#1e66f5"]),
    ("Dracula", ["#282a36", "#44475a", "#f8f8f2", "#bd93f9"]),
    ("Nord", ["#2e3440", "#3b4252", "#eceff4", "#88c0d0"]),
    ("Alto contraste", ["#000000", "#000000", "#ffffff", "#ffff00"]),
];

impl Config {
    /// Repõe cores e apresentação (mantém posição, tamanho, opacidade e layout).
    pub fn reset_look(&mut self) {
        let d = Config::default();
        self.bg_color = d.bg_color;
        self.key_color = d.key_color;
        self.key_text_color = d.key_text_color;
        self.accent_color = d.accent_color;
        self.font = d.font;
        self.gap = d.gap;
        self.radius = d.radius;
        self.font_scale = d.font_scale;
        self.show_sub = d.show_sub;
    }

    fn path() -> PathBuf {
        dir().join("config.toml")
    }

    pub fn load() -> Self {
        std::fs::read_to_string(Self::path())
            .ok()
            .and_then(|s| toml::from_str(&s).ok())
            .unwrap_or_default()
    }

    pub fn save(&self) {
        let _ = std::fs::create_dir_all(dir());
        if let Ok(s) = toml::to_string_pretty(self) {
            let _ = std::fs::write(Self::path(), s);
        }
    }
}
