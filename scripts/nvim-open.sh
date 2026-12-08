#!/usr/bin/env bash
# nvim-open.sh FILE [LINE] — open FILE (at LINE) in this tmux session's nvim and
# jump to that nvim's pane.
#
# "This session's nvim" is the one listening on
#   /tmp/nvim-tmux-$USER/<session>.sock
# which ~/.config/nvim/lua/custom/tmux_socket.lua sets up. If there is no such
# nvim (or we're not in tmux) it runs nvim in the foreground instead, so
# callers like lazygit (os.edit, editInTerminal: true) always get an editor.
#
# Uses :drop, so a file already open in a window gets focus instead of being
# opened twice, and unsaved changes in the current buffer never block it.

set -u
file=${1:?usage: nvim-open.sh FILE [LINE]}
line=${2:-}

# True if $1 is a socket we own, in a real 0700 directory we own (neither one
# a symlink). /tmp is shared, so this keeps another account's planted folder
# or socket from receiving our file paths. Mirrors tmux_socket.lua's checks.
own_socket() {
  local d=${1%/*}
  [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] && [ "$(stat -f %Lp "$d")" = 700 ] &&
    [ -S "$1" ] && [ ! -L "$1" ] && [ -O "$1" ]
}

foreground() {
  if [ -n "$line" ]; then exec nvim "+$line" "$file"; else exec nvim "$file"; fi
}

[ -n "${TMUX:-}" ] || foreground

if [ -n "${TMUX_PANE:-}" ]; then
  session=$(tmux display-message -p -t "$TMUX_PANE" '#S' 2>/dev/null)
else
  session=$(tmux display-message -p '#S' 2>/dev/null)
fi
[ -n "$session" ] || foreground
sock="/tmp/nvim-tmux-$USER/$(printf '%s' "$session" | tr -c 'A-Za-z0-9._-' '_').sock"
own_socket "$sock" || foreground

# Absolute path: the remote nvim's cwd may differ from ours.
case "$file" in
  /*) abs=$file ;;
  *)  abs="$PWD/$file" ;;
esac
esc=${abs//\'/\'\'} # single quotes double up inside a Vim '...' string
jump=""
case "$line" in ''|*[!0-9]*) ;; *) jump="+$line " ;; esac

# Run :drop, then return that nvim's own $TMUX_PANE (item [1]) so we can focus
# it. silent! keeps an error inside nvim from failing the call, which would
# otherwise fall through to a second, foreground nvim.
pane=$(nvim --server "$sock" --remote-expr \
  "[execute('silent! drop $jump' . fnameescape('$esc')), \$TMUX_PANE][1]" \
  </dev/null 2>/dev/null) || foreground
[ -n "$pane" ] || foreground

tmux select-window -t "$pane" \; select-pane -t "$pane" 2>/dev/null
exit 0
