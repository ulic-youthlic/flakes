use palc::Parser;

/// Write light/dark theme keys into the XSETTINGS property.
#[derive(Debug, Parser)]
#[command(name = "xsettings-theme")]
pub(crate) struct Cli {
    /// GTK theme name to advertise (e.g. adw-gtk3 or adw-gtk3-dark)
    #[arg(long, default_value = "adw-gtk3-dark")]
    theme: String,

    /// Icon theme name
    #[arg(long, default_value = "Adwaita")]
    icon_theme: String,

    /// Cursor theme name
    #[arg(long, default_value = "catppuccin-mocha-dark-cursors")]
    cursor_theme: String,

    /// Font name, as `Family Size`
    #[arg(long, default_value = "Adwaita Sans 11")]
    font: String,
}

impl Cli {
    /// The XSETTINGS names this helper writes, with their values.
    pub(crate) fn keys(&self) -> [(&'static str, &str); 4] {
        [
            ("Net/ThemeName", &self.theme),
            ("Net/IconThemeName", &self.icon_theme),
            ("Gtk/CursorThemeName", &self.cursor_theme),
            ("Gtk/FontName", &self.font),
        ]
    }

    pub(crate) fn theme(&self) -> &str {
        &self.theme
    }
}
