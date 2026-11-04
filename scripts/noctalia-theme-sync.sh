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

# KConfig reads system.kdeglobals as defaults beneath kdeglobals, so color
# groups that Plasma's tools write to kdeglobals would hide the scheme.
config="${XDG_CONFIG_HOME:-$HOME/.config}"
color_groups='^\[(Colors:|ColorEffects:|WM\])'
if grep -qsE "$color_groups" "$config/kdeglobals"; then
  color_groups=$color_groups gawk -i inplace \
    '/^\[/ { drop = $0 ~ ENVIRON["color_groups"] } !drop' "$config/kdeglobals"
fi

if [ "$mode" = light ]; then
  qt_scheme=BreezeLight
else
  qt_scheme=BreezeDark
fi
# Linked through the system profile, so the link follows Breeze upgrades and
# never points at a garbage-collected store path.
ln -sfn "/run/current-system/sw/share/color-schemes/$qt_scheme.colors" \
  "$config/system.kdeglobals"

# Running Qt apps reload their palette on this signal. The first argument, 0,
# is PaletteChanged.
dbus-send --session --type=signal /KGlobalSettings \
  org.kde.KGlobalSettings.notifyChange int32:0 int32:0
