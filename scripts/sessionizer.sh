#!/usr/bin/env bash
# sessionizer.sh — fzf popup over every worktree your smug configs know about.
# Picking one switches to its tmux session, or starts the session with smug
# first. Bound to prefix + o (as a popup) in tmux.conf.
#
# Where the list comes from (there is no hardcoded repo list):
#   * a smug config whose root ends in ${wt} (server-wt.yml has
#     root: ~/dev/flowplan-server/${wt}) marks a bare-repo project. Every
#     worktree of that repo is listed and started with
#     `smug start server-wt wt=<worktree dir name>`.
#   * any other smug config whose root exists and isn't already listed
#     (shared-package.yml) is listed and started with `smug start <config>`.
#   * live sessions that match none of the above (ad-hoc ones) are listed
#     too, so this doubles as a session switcher.
#
# An entry is matched to a running session by the session's start directory,
# not by name, so renamed or smugx-cloned sessions (2-server-1) are found.
# Running sessions are marked with a green ● and listed first; the session
# you're in is marked with a bold yellow →.
#
# Keys: type to filter · enter switch/start · ctrl-x kill that entry's session
#       (asks first) · esc close
#
# Works with macOS's bash 3.2 (no associative arrays).

set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
self="$0"
cfg_dir="$HOME/.config/smug"
tab=$(printf '\t')

pause() { read -rsn1 -p "$1  (press any key)"; }

# "start_dir<TAB>session_name" for every running session.
live_sessions() {
  tmux list-sessions -F "#{session_path}${tab}#{session_name}" 2>/dev/null
}

# $1 = directory -> name of the session started there, or nothing.
session_for() {
  live_sessions | awk -F'\t' -v d="${1%/}" '$1 == d { print $2; exit }'
}

# $1 = file, $2 = top-level key -> its value (good enough for smug's flat yml).
yaml_field() { sed -n "s/^$2:[[:space:]]*//p" "$1" | head -1; }

# $1 = repo -> "worktree_path<TAB>branch" for each non-bare worktree.
worktrees() {
  git -C "$1" worktree list --porcelain 2>/dev/null | awk '
    function flush() { if (p != "" && !bare) print p "\t" b; p = ""; b = ""; bare = 0 }
    /^worktree / { flush(); p = substr($0, 10) }
    /^bare$/     { bare = 1 }
    /^branch /   { b = substr($0, 8); sub("^refs/heads/", "", b) }
    /^detached$/ { b = "(detached)" }
    END          { flush() }'
}

# Candidate entries, one per line: "dir<TAB>smug args<TAB>title<TAB>branch".
# smug args is empty when no config covers the dir (plain tmux session).
candidates() {
  local f cfg root repo dir branch seen=""
  # Pass 1: worktree projects (root ends in ${wt}).
  for f in "$cfg_dir"/*.yml; do
    root=$(yaml_field "$f" root)
    root=${root/#\~/$HOME}
    case "$root" in */'${wt}') ;; *) continue ;; esac
    cfg=$(basename "$f" .yml)
    repo=${root%/*}
    while IFS="$tab" read -r dir branch; do
      [ -n "$dir" ] || continue
      if [ "${dir%/*}" = "$repo" ]; then
        printf '%s\t%s\t%s\t%s\n' "$dir" "$cfg wt=${dir##*/}" "$(basename "$repo")/${dir##*/}" "$branch"
      else # worktree outside the repo dir: smug's root wouldn't match it
        printf '%s\t\t%s\t%s\n' "$dir" "$(basename "$repo")/${dir##*/}" "$branch"
      fi
      seen="$seen$dir$tab"
    done < <(worktrees "$repo")
  done
  # Pass 2: fixed-root configs whose directory exists and isn't listed yet.
  for f in "$cfg_dir"/*.yml; do
    root=$(yaml_field "$f" root)
    root=${root/#\~/$HOME}
    root=${root%/}
    case "$root" in *'${'*) continue ;; esac
    [ -d "$root" ] || continue
    case "$tab$seen" in *"$tab$root$tab"*) continue ;; esac
    branch=$(git -C "$root" branch --show-current 2>/dev/null)
    printf '%s\t%s\t%s\t%s\n' "$root" "$(basename "$f" .yml)" "$(basename "$root")" "$branch"
    seen="$seen$root$tab"
  done
}

# $1 = session name, $2 = current session -> coloured marker + padded name:
#   → bold yellow  the session you're in
#   ● green        another running session
session_label() {
  if [ "$1" = "$2" ]; then
    printf '\033[1;33m→ %-24s\033[0m' "$1"
  else
    printf '\033[32m● %-24s\033[0m' "$1"
  fi
}

# fzf input lines: "dir<TAB>smug args<TAB>display". Running sessions first.
list() {
  local cur dir args title branch name known=""
  cur=$(tmux display-message -p '#S' 2>/dev/null)
  {
    while IFS="$tab" read -r dir args title branch; do
      known="$known$dir$tab"
      name=$(session_for "$dir")
      if [ -n "$name" ]; then
        printf '0\t%s\t%s\t%s %-34s \033[2m%s\033[0m\n' \
          "$dir" "$args" "$(session_label "$name" "$cur")" "$title" "$branch"
      else
        printf '1\t%s\t%s\t  %-24s %-34s \033[2m%s\033[0m\n' \
          "$dir" "$args" "" "$title" "$branch"
      fi
    done < <(candidates)
    # Running sessions no smug config/worktree accounts for.
    while IFS="$tab" read -r dir name; do
      case "$tab$known" in *"$tab${dir%/}$tab"*) continue ;; esac
      printf '0\t%s\t\t%s \033[2m%s\033[0m\n' \
        "${dir%/}" "$(session_label "$name" "$cur")" "${dir/#$HOME/~}"
    done < <(live_sessions)
  } | sort -s -t "$tab" -k1,1 | cut -f2-
}

preview() { # $1 = dir
  local dir=$1 name
  name=$(session_for "$dir")
  printf '\033[1m%s\033[0m\n' "${dir/#$HOME/~}"
  if [ -n "$name" ]; then
    printf '\n\033[32msession %s\033[0m\n' "$name"
    tmux list-windows -t "=$name" -F '  #{window_index}: #{window_name}#{?window_active, *,}' 2>/dev/null
  else
    printf '\n\033[2mno session yet: enter starts one\033[0m\n'
  fi
  if git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
    printf '\n\033[1mbranch\033[0m %s\n' "$(git -C "$dir" branch --show-current 2>/dev/null)"
    printf '\n\033[1mchanges\033[0m\n'
    git -C "$dir" -c color.status=always status --short 2>/dev/null | head -15
    printf '\n\033[1mrecent commits\033[0m\n'
    git -C "$dir" log --oneline --color=always -8 2>/dev/null
  fi
}

kill_session() { # $1 = dir
  local name ans
  name=$(session_for "$1")
  [ -n "$name" ] || { pause "No session runs in ${1/#$HOME/~}"; return; }
  read -rsn1 -p "Kill session '$name' (its nvim, dev server and claude too)? [y/N] " ans
  [ "$ans" = y ] && tmux kill-session -t "=$name"
}

open() { # $1 = dir, $2 = smug args (may be empty)
  local dir=$1 args=$2 name out
  name=$(session_for "$dir")
  if [ -z "$name" ]; then
    if [ -n "$args" ]; then
      # shellcheck disable=SC2086 # args is "config [wt=name]", split on purpose
      if ! out=$(smug start $args --detach 2>&1); then
        printf '%s\n' "$out"
        pause "smug start $args failed"
        return 1
      fi
    else
      name=$(basename "$(dirname "$dir")")-$(basename "$dir")
      name=$(printf '%s' "$name" | tr -c 'A-Za-z0-9_-' '_')
      tmux new-session -d -s "$name" -c "$dir" || { pause "Could not create '$name'"; return 1; }
    fi
    name=$(session_for "$dir")
    [ -n "$name" ] || { pause "Started, but found no session in ${dir/#$HOME/~}"; return 1; }
  fi
  tmux switch-client -t "=$name"
}

case "${1:-}" in
  --list)    list; exit ;;
  --preview) preview "$2"; exit ;;
  --kill)    kill_session "$2"; exit ;;
esac

[ -n "${TMUX:-}" ] || { echo "sessionizer: run inside tmux" >&2; exit 1; }

sel=$(list | fzf \
  --ansi --no-sort --layout=reverse \
  --delimiter="$tab" --with-nth=3 \
  --border=rounded --border-label-pos=0:bottom \
  --border-label=" enter switch/start  ·  ctrl-x kill session  ·  esc close " \
  --prompt='worktree> ' \
  --preview="'$self' --preview {1}" \
  --preview-window='right,45%,border-left' \
  --bind="ctrl-x:execute('$self' --kill {1})+reload('$self' --list)") || exit 0

IFS="$tab" read -r dir args _ <<EOF
$sel
EOF
open "$dir" "$args"
