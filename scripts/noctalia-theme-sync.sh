# shellcheck shell=bash
# Body only: buildBashTool wraps this with a shebang, `set -euo pipefail` and a
# PATH built from the overlay's runtimeInputs.
#
# Runs from Noctalia's theme_mode_changed and started hooks, and switches both
# the GTK and the Qt light/dark theme.
#
# theme_mode_changed furnishes NOCTALIA_THEME_MODE. `started` has no mode in the
# environment (and the first resolve at login does not fire theme_mode_changed),
# so ask the shell over IPC, which is up before startup hooks run. Noctalia
# writes color-scheme with an async write, so that key is only a fallback in case
# IPC times out.

mode="${NOCTALIA_THEME_MODE:-}"

if [ -z "$mode" ]; then
  mode=$(noctalia msg theme-mode-get 2>/dev/null || true)
fi
if [ "$mode" != dark ] && [ "$mode" != light ]; then
  case "$(dconf read /org/gnome/desktop/interface/color-scheme 2>/dev/null || true)" in
  *light*) mode=light ;;
  *) mode=dark ;;
  esac
fi

if [ "$mode" = light ]; then
  theme=adw-gtk3
  scheme=prefer-light
else
  theme=adw-gtk3-dark
  scheme=prefer-dark
fi

# gtk-theme is what GTK3 apps follow. GTK3 has no color-scheme concept at all, so
# its light/dark variant can only be selected by theme name.
dconf write /org/gnome/desktop/interface/gtk-theme "'$theme'"

# color-scheme is what libadwaita apps follow (through the desktop portal), and
# Noctalia only writes it from its built-in template pipeline, which is disabled
# here because those templates also inject Noctalia's own CSS into GTK apps.
# Writing it from this hook keeps the key in step with the mode without that.
dconf write /org/gnome/desktop/interface/color-scheme "'$scheme'"

# X11 GTK apps read XSETTINGS, not dconf, so they need the same theme name written
# to the XSETTINGS property. xwayland-satellite owns the selection (for DPI); the
# helper rewrites that property in place and preserves the satellite's keys.
# No-op when no X display exists.
if [ -n "${DISPLAY:-}" ]; then
  xsettings-theme --theme "$theme" || true
fi

# Qt apps run KDE's platform theme (QT_QPA_PLATFORMTHEME=kde, Qt 5 and 6), which
# reads the color groups in kdeglobals. plasma-apply-colorscheme writes them and
# sends the notifyChange signal that makes running apps reload. It is a no-op
# when kdeglobals already names the requested scheme.
#
# Its X11 side effects are not wanted here, so it runs detached from X: without
# DISPLAY its `xrdb -merge` (colors, plus Xcursor.theme from kcminputrc, which
# would be breeze_cursors) and the root-window cursor reset both fail quietly.
# The offscreen platform keeps it off Wayland too; it only needs QColor.
# It also pushes GTK_RC_FILES/GTK2_RC_FILES into the session environment when
# they are unset, so pass them along as set (keeping any existing value).
if [ "$mode" = light ]; then
  qt_scheme=BreezeLight
else
  qt_scheme=BreezeDark
fi
env -u DISPLAY \
  QT_QPA_PLATFORM=offscreen \
  GTK_RC_FILES="${GTK_RC_FILES-}" \
  GTK2_RC_FILES="${GTK2_RC_FILES-}" \
  plasma-apply-colorscheme "$qt_scheme"
