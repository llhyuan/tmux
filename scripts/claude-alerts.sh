#!/usr/bin/env bash
# Emit a status-line segment naming every session with a pending BELL alert
# (a Claude Code Notification hook fired there). Empty when none.
#
# Background colour reflects the *nature* of the notification, which
# claude-notify.sh records in ~/.config/tmux/state/claude-alert-<session>:
#   perm  needs your permission   -> @thm_urgent  (blocking)
#   wait  waiting for your input  -> @thm_warn    (your turn)
#   info  everything else         -> @thm_info    (informational)
# Colours come from the palette in themes/*.conf (sourced by tmux.conf).
# An alert with no state file falls back to @thm_warn. State files for sessions
# that are no longer alerting are swept so a stale colour can't haunt the bar.
#
# Icon = Nerd Font nf-fa-bell (U+F0F3). To change it, swap the octal UTF-8
# bytes below (portable across bash versions, unlike \u escapes):
#   U+F0F3  bell (filled)      \357\203\263
#   U+F0A2  bell (outline)     \357\202\242
icon=$(printf '\357\203\263')
state_dir="$HOME/.config/tmux/state"
read -r c_bg c_urgent c_warn c_info <<<"$(tmux display -p '#{@thm_bg} #{@thm_urgent} #{@thm_warn} #{@thm_info}' 2>/dev/null)"

# True if a live `claude` process is rooted in one of session:window's panes.
# claude-clear-alert.sh only sweeps a state file while Claude is alive to
# receive a window-switch or prompt-submit; a Claude that *exits* (or a
# resurrect restore that renumbers/repurposes the window) leaves an orphan file
# that would otherwise light the bell forever. This lets the renderer self-heal.
claude_alive_in() {
  local sess=$1 win=$2 panepids pid p
  panepids=$(tmux list-panes -t "${sess}:${win}" -F '#{pane_pid}' 2>/dev/null) || return 1
  [ -n "$panepids" ] || return 1
  for pid in $(pgrep -f claude 2>/dev/null); do
    p=$pid
    while [ "${p:-0}" -gt 1 ] 2>/dev/null; do
      case " $panepids " in *" $p "*) return 0 ;; esac
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
      [ -z "$p" ] && break
    done
  done
  return 1
}

tmux list-sessions -F '#{session_name}' 2>/dev/null | while IFS= read -r s; do
  safe=$(printf '%s' "$s" | tr -c 'A-Za-z0-9._-' '_')
  # Pass 1 — self-heal: evict every alert file whose window no longer hosts a
  # live Claude. A dedicated pass (not folded into the render loop below) so
  # the render loop's early `break` on the first `perm` can't skip an orphan.
  for f in "$state_dir/claude-alert-${safe}"-*; do
    [ -f "$f" ] || continue
    window=${f##*-}
    claude_alive_in "$s" "$window" || rm -f "$f" 2>/dev/null
  done
  # Pass 2 — render: pick the highest-priority surviving alert for this session.
  urgent=
  for f in "$state_dir/claude-alert-${safe}"-*; do
    [ -f "$f" ] || continue
    c=$(cat "$f" 2>/dev/null)
    case "$c" in
      perm) urgent=perm; break ;;
      wait) urgent=wait ;;
      info) [ -z "$urgent" ] && urgent=info ;;
    esac
  done
  [ -z "$urgent" ] && continue
  case "$urgent" in
    perm) bg=$c_urgent ;;   # needs permission
    info) bg=$c_info ;;     # informational
    *)    bg=$c_warn ;;     # waiting / unknown
  esac
  printf ' #[fg=%s,bg=%s,bold]  %s %s  #[default]' "$c_bg" "$bg" "$icon" "$s"
done
