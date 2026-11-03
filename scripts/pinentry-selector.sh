# shellcheck shell=bash
# buildBashTool adds the shebang and `set -euo pipefail`. Add new commands to
# the overlay's runtimeInputs.

# gpg passes the client's session type to the agent, and SSH logins are "tty".
# Prompt in that terminal, because pinentry-gnome3 would open its dialog on the
# desktop through the agent's D-Bus.
if [ "${XDG_SESSION_TYPE-}" = tty ]; then
  exec pinentry-tty "$@"
fi

# pinentry-gnome3 handles every other case, falling back to curses without D-Bus
# or a GCR prompter.
exec pinentry-gnome3 "$@"
