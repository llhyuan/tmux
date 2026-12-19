#!/usr/bin/env bash
# Status bar segments, coloured from the @thm_* palette (themes/*.conf):
#   left  = session name + window:pane index
#   right = [Claude cross-session alerts] + time
# Re-applied for ~10s after startup in case a plugin loaded by TPM overwrites
# them. `once` = apply a single time (used for immediate reload/verification).

# Left: session on a quiet grey block, then window:pane on the segment colour, fading
# into the bar with powerline arrows. #{@thm_*} is expanded at draw time.
left="#[fg=#{@thm_fg},bg=#{@thm_select}] #S #[fg=#{@thm_select},bg=#{@thm_seg}]#[fg=#{@thm_subtle},bg=#{@thm_seg}] #I:#P #[fg=#{@thm_seg},bg=#{@thm_bar},nobold]"

# Right: alert segment (empty unless a Claude is waiting) + one grey block
# (weekday, MM-DD, time) that mirrors the left session block.
right="#(~/.config/tmux/scripts/claude-alerts.sh)#[fg=#{@thm_fg},bg=#{@thm_select}] %a %m-%d %H:%M:%S #[default]"

apply() {
  tmux set -g status-left-length 60
  tmux set -g status-right-length 150
  [ "$(tmux show -gqv status-left)"  = "$left"  ] || tmux set -g status-left  "$left"
  [ "$(tmux show -gqv status-right)" = "$right" ] || tmux set -g status-right "$right"
}

if [ "$1" = "once" ]; then apply; exit 0; fi
for _ in $(seq 1 10); do apply; sleep 1; done
