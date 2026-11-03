# shellcheck shell=bash
# buildBashTool adds the shebang and `set -euo pipefail`. Add new commands to
# the overlay's runtimeInputs.
#
# Noctalia's started hook sets no NOCTALIA_THEME_MODE, so ask the shell over
# IPC, which is up before startup hooks run. color-scheme is only a fallback,
# because Noctalia writes it asynchronously.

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

# GTK3 has no color-scheme, so it picks light or dark by theme name.
dconf write /org/gnome/desktop/interface/gtk-theme "'$theme'"

# Written last, because a gtk-theme write after it makes GTK4 apps re-parse
# their theme as light.
dconf write /org/gnome/desktop/interface/color-scheme "'$scheme'"

# X11 GTK apps read their theme from XSETTINGS instead of dconf.
if [ -n "${DISPLAY:-}" ]; then
  xsettings-theme --theme "$theme" || true
fi

# Unsetting DISPLAY makes plasma-apply-colorscheme's `xrdb -merge` and
# root-window cursor reset fail quietly, so X11 apps keep their colors and
# cursor. It needs no display, so offscreen keeps it off Wayland too. Setting
# GTK_RC_FILES and GTK2_RC_FILES, empty if unset, stops it exporting them to
# the session environment.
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
