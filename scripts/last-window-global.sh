#!/usr/bin/env bash
# Jump to the globally-tracked previous window (see track-window.sh), crossing
# sessions if needed. Bound to prefix+Space in place of tmux's per-session
# last-window. switch-client moves us to the right session; select-window then
# lands on the exact window. Both moves re-fire the tracking hooks, which shifts
# prev<->current and yields ping-pong between the last two windows.

state_dir="$HOME/.config/tmux/state"
prev=$(cat "$state_dir/win-prev" 2>/dev/null)
[ -n "$prev" ] || exit 0

# Bail quietly if the remembered window has since been closed.
tmux has-session -t "${prev%%:*}" 2>/dev/null || exit 0

tmux switch-client -t "$prev" 2>/dev/null
tmux select-window -t "$prev" 2>/dev/null
