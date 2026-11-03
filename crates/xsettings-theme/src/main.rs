//! Sets the theme keys in the XSETTINGS property and keeps every other entry.
//!
//! The property is rewritten in place on the window that owns `_XSETTINGS_S0`,
//! normally xwayland-satellite's. Running X11 apps re-read it on
//! PropertyNotify.
//!
//! Other entries must survive because GTK deletes any setting missing from the
//! blob, and the satellite's DPI keys are what keep X11 apps scaled.
//!
//! The blob format follows the [XSETTINGS specification][fmt].
//!
//! [fmt]: https://dueno.pages.freedesktop.org/xdg-specs/xsettings-spec/latest/ar01s04.html

mod cli;
mod error;
mod xsettings;

use palc::Parser as _;
use snafu::ResultExt as _;
use x11rb::protocol::xproto::{AtomEnum, ConnectionExt as _, PropMode};
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

use crate::cli::Cli;
use crate::error::{ConnectSnafu, NoOwnerSnafu, ReplySnafu, Result, SendRequestSnafu};
use crate::xsettings::XSettings;

fn atom(conn: &RustConnection, name: &'static str) -> Result<u32> {
    Ok(conn
        .intern_atom(false, name.as_bytes())
        .context(SendRequestSnafu {
            request: "intern_atom",
        })?
        .reply()
        .context(ReplySnafu {
            request: "intern_atom",
        })?
        .atom)
}

fn run(cli: &Cli) -> Result<()> {
    let (conn, _screen_num) = x11rb::connect(None).context(ConnectSnafu)?;

    let selection = atom(&conn, "_XSETTINGS_S0")?;
    let property = atom(&conn, "_XSETTINGS_SETTINGS")?;

    let owner = conn
        .get_selection_owner(selection)
        .context(SendRequestSnafu {
            request: "get_selection_owner",
        })?
        .reply()
        .context(ReplySnafu {
            request: "get_selection_owner",
        })?
        .owner;

    if owner == x11rb::NONE {
        return NoOwnerSnafu.fail();
    }

    let reply = conn
        .get_property(false, owner, property, AtomEnum::ANY, 0, 1 << 20)
        .context(SendRequestSnafu {
            request: "get_property",
        })?
        .reply()
        .context(ReplySnafu {
            request: "get_property",
        })?;

    let mut settings = if reply.value.is_empty() {
        XSettings::empty()
    } else {
        XSettings::parse(&reply.value)?
    };

    for (name, value) in cli.keys() {
        settings.set(name, value);
    }
    let serial = settings.bump();

    conn.change_property8(
        PropMode::REPLACE,
        owner,
        property,
        property,
        &settings.blob(),
    )
    .context(SendRequestSnafu {
        request: "change_property8",
    })?
    .check()
    .context(ReplySnafu {
        request: "change_property8",
    })?;

    println!(
        "xsettings-theme: serial={serial} entries={} theme={}",
        settings.len(),
        cli.theme()
    );
    Ok(())
}

fn main() {
    let cli = Cli::parse();
    if let Err(err) = run(&cli) {
        eprintln!("xsettings-theme: {err}");
        std::process::exit(1);
    }
}
