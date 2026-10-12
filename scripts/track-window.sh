#!/usr/bin/env bash
# Maintain a GLOBAL "previous window" across sessions, so a last-window toggle
# can ping-pong between the two most-recently-focused windows even when they
# live in different sessions (tmux's built-in last-window is per-session only).
#
# Fired by after-select-window (intra-session moves) and client-session-changed
# (cross-session moves). The hook passes the freshly-focused location as
# "session:window" ($1). We keep two files:
#   win-current  where you are now
#   win-prev     where you were before that  <- the toggle target
# On each real change we shift current -> prev, new -> current.

state_dir="$HOME/.config/tmux/state"
cur_file="$state_dir/win-current"
prev_file="$state_dir/win-prev"

new="$1"
# A bare "session:" (no window) or empty arg means the hook fired without a
# resolvable window — nothing trustworthy to record.
case "$new" in ''|*:) exit 0 ;; esac

mkdir -p "$state_dir" 2>/dev/null
cur=$(cat "$cur_file" 2>/dev/null)

# Only shift when the location actually changed, so repeated hooks for the same
# window don't clobber prev with current.
if [ "$new" != "$cur" ]; then
  [ -n "$cur" ] && printf '%s' "$cur" > "$prev_file" 2>/dev/null
  printf '%s' "$new" > "$cur_file" 2>/dev/null
fi
