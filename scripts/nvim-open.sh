#!/usr/bin/env bash
# nvim-open.sh FILE [LINE] — open FILE (at LINE) in this tmux session's nvim and
# jump to that nvim's pane.
#
# "This session's nvim" is the one listening on
#   /tmp/nvim-tmux-$USER/<session>.sock
# which ~/.config/nvim/lua/custom/tmux_socket.lua sets up. If there is no such
# nvim (or we're not in tmux) it starts one instead: in this terminal if there
# is one, otherwise in a new tmux window. lazygit runs this without a terminal
# (os.edit, editInTerminal: false) so it never suspends or asks "Press enter to
# return to lazygit"; the new window's nvim then becomes the session's nvim.
#
# Uses :drop, so a file already open in a window gets focus instead of being
# opened twice, and unsaved changes in the current buffer never block it.
#
# Without LINE the cursor goes to the file's first change against HEAD
# (staged or unstaged), centred; with no changes it stays where it was.

set -u
file=${1:?usage: nvim-open.sh FILE [LINE]}
line=${2:-}

# Absolute path: the remote nvim's cwd may differ from ours.
case "$file" in
  /*) abs=$file ;;
  *)  abs="$PWD/$file" ;;
esac

# First changed line in the working copy vs HEAD: the new-side start of the
# first hunk header "@@ -a,b +N,c @@". A pure deletion at the top gives 0.
if [ -z "$line" ]; then
  line=$(git -C "${abs%/*}" diff --no-ext-diff --no-color -U0 HEAD -- "$abs" 2>/dev/null |
    sed -nE 's/^@@ -[0-9,]+ \+([0-9]+).*/\1/p' | head -1)
  [ "$line" = 0 ] && line=1
fi

# True if $1 is a socket we own, in a real 0700 directory we own (neither one
# a symlink). /tmp is shared, so this keeps another account's planted folder
# or socket from receiving our file paths. Mirrors tmux_socket.lua's checks.
own_socket() {
  local d=${1%/*}
  [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] && [ "$(stat -f %Lp "$d")" = 700 ] &&
    [ -S "$1" ] && [ ! -L "$1" ] && [ -O "$1" ]
}

foreground() {
  local args=("$file")
  [ -n "$line" ] && args=("+$line" "$file")
  if [ -t 0 ] && [ -t 1 ]; then exec nvim "${args[@]}"; fi
  # Several arguments: tmux runs nvim directly, no shell, so paths need no quoting.
  if [ -n "${TMUX:-}" ]; then exec tmux new-window -c "$PWD" nvim "${args[@]}"; fi
  echo "nvim-open.sh: no nvim to open $file in (no terminal, not in tmux)" >&2
  exit 1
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

esc=${abs//\'/\'\'} # single quotes double up inside a Vim '...' string
jump=""
case "$line" in ''|*[!0-9]*) ;; *) jump=", 'call cursor($line, 1)', 'normal! zz'" ;; esac

# Run :drop (and the jump), then return that nvim's own $TMUX_PANE (item [1])
# so we can focus it. silent! keeps an error inside nvim from failing the call, which would
# otherwise fall through to a second, foreground nvim.
#
# The call is capped at $timeout seconds. --remote-expr waits as long as the
# remote nvim can't answer: a "-- More --" prompt (no limit), a running :!cmd,
# a sync LSP request, or a suspended (Ctrl-Z) nvim. lazygit runs this script
# on its UI thread, so lazygit froze for that whole time. perl's alarm survives
# exec and kills the client with SIGALRM (exit 142); macOS has no `timeout`.
timeout=2
pane=$(perl -e 'alarm shift; exec @ARGV' "$timeout" nvim --server "$sock" --remote-expr \
  "[execute(['silent! drop ' . fnameescape('$esc')$jump]), \$TMUX_PANE][1]" \
  </dev/null 2>/dev/null)
rc=$?
if [ "$rc" = 142 ]; then
  # Busy, not gone: don't start a second nvim on the same file. Jump to the
  # session's nvim so whatever is holding it (usually -- More --) is in view.
  busy=$(tmux list-panes -s -t "$session" -F '#{pane_id} #{pane_current_command}' 2>/dev/null |
    awk '$2 == "nvim" { print $1; exit }')
  if [ -n "$busy" ]; then
    tmux select-window -t "$busy" \; select-pane -t "$busy" 2>/dev/null
  fi
  tmux display-message -d 4000 "nvim-open: nvim is busy (a -- More -- prompt?), so ${file##*/} wasn't opened" 2>/dev/null
  exit 0
fi
[ "$rc" = 0 ] && [ -n "$pane" ] || foreground

tmux select-window -t "$pane" \; select-pane -t "$pane" 2>/dev/null
exit 0
