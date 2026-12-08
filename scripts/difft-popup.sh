#!/usr/bin/env bash
# Difftastic review of everything uncommitted in a worktree (staged + unstaged
# vs HEAD, plus untracked files), as an fzf file picker with a live preview.
# Bound to prefix + G in tmux.conf as a full-screen popup. Opened over an nvim
# pane, it preselects the file nvim is showing (or notes that it is unchanged).
#
# Picker keys:
#   type         fuzzy-filter file names
#   up/down      move between files (preview follows)
#   enter        open that file's diff full screen in less (q returns here)
#   ctrl-a       all files, one after another, in less (q returns here)
#   ctrl-d/u     scroll the preview half a page down/up
#   ctrl-/       preview layout: right 70% -> top 80% -> hidden
#   ctrl-r       refresh the file list
#   esc          close
# Inside less: space/b page, /pattern search, n/N next/prev match, q back.

self="$0"

pause() { read -rsn1 -p "$1  (press any key)"; }

term_width() {
  local w
  w=$(stty size </dev/tty 2>/dev/null | cut -d' ' -f2)
  echo "${w:-$(tput cols)}"
}

# "XY path" lines for every changed file. Renames show the new path.
list_files() {
  git status --porcelain=v1 -uall | sed -E 's/^(..) (.* -> )?/\1 /'
}

# Difftastic output for one file. $1 = two-char status, $2 = path.
diff_file() {
  export DFT_COLOR=always
  if [ "$1" = "??" ]; then
    difft /dev/null "$2"
  else
    git -c diff.external=difft diff --ext-diff HEAD -- "$2"
  fi
}

# Absolute path of the file shown in this session's nvim. Asks nvim over its
# RPC socket; falls back to the alternate file when a sidebar (neo-tree etc.)
# has focus.
#   1. the session socket /tmp/nvim-tmux-$USER/<session>.sock (set up by
#      ~/.config/nvim/lua/custom/tmux_socket.lua). Works even when the popup
#      is opened over another window, e.g. while reviewing Claude's changes.
#   2. otherwise, an nvim in the pane under the popup, via its default socket
#      ($TMPDIR/nvim.$USER/*/nvim.<pid>.0).
nvim_current_file() {
  local cmd pid p s sock pids session
  session=$(tmux display -p '#S' 2>/dev/null)
  s="/tmp/nvim-tmux-$USER/$(printf '%s' "$session" | tr -c 'A-Za-z0-9._-' '_').sock"
  # Only a socket we own, in a real 0700 dir we own (/tmp is shared; see
  # own_socket in nvim-open.sh).
  if [ -n "$session" ] && [ -d "${s%/*}" ] && [ ! -L "${s%/*}" ] && [ -O "${s%/*}" ] &&
    [ "$(stat -f %Lp "${s%/*}")" = 700 ] && [ -S "$s" ] && [ ! -L "$s" ] && [ -O "$s" ]; then
    nvim --headless --server "$s" --remote-expr \
      'filereadable(expand("%:p")) ? expand("%:p") : expand("#:p")' </dev/null 2>/dev/null && return
  fi
  read -r cmd pid < <(tmux display -p '#{pane_current_command} #{pane_pid}' 2>/dev/null)
  [ "$cmd" = nvim ] || return
  # The pane's process may be a shell or nvim itself; nvim's RPC server is a
  # child of the UI process. Check the pane pid and two levels of children.
  pids="$pid"
  for p in $(pgrep -P "$pid"); do pids="$pids $p $(pgrep -P "$p" | tr '\n' ' ')"; done
  for p in $pids; do
    for s in "${TMPDIR%/}"/nvim."$USER"/*/nvim."$p".0; do
      [ -S "$s" ] && { sock=$s; break 2; }
    done
  done
  [ -n "$sock" ] || return
  nvim --headless --server "$sock" --remote-expr \
    'filereadable(expand("%:p")) ? expand("%:p") : expand("#:p")' </dev/null 2>/dev/null
}

case "$1" in
  --preview)  # called by fzf: $2 = status, $3 = path
    export DFT_WIDTH="${FZF_PREVIEW_COLUMNS:-$(term_width)}"
    diff_file "$2" "$3"
    exit ;;
  --open)     # called by fzf on enter
    export DFT_WIDTH=$(term_width)
    diff_file "$2" "$3" | less -R
    exit ;;
  --all)      # called by fzf on ctrl-a
    export DFT_WIDTH=$(term_width)
    list_files | while read -r st path; do diff_file "$st" "$path"; done | less -R
    exit ;;
  --list)
    list_files
    exit ;;
esac

# Never exit silently: with display-popup -E a quick exit looks like a flicker.
cd "${1:-.}" || { pause "Cannot cd to '${1}'"; exit 1; }

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  pause "Not a git repository: $PWD"
  exit 0
fi

top=$(git rev-parse --show-toplevel)
cd "$top" || exit 1   # git status --porcelain paths are relative to the root
repo=$(basename "$top")
branch=$(git branch --show-current 2>/dev/null)

if [ -z "$(list_files)" ]; then
  pause "No changes in $repo"
  exit 0
fi

# If the popup was opened over an nvim pane, preselect the file nvim is showing.
header="$repo · ${branch:-detached}"
start_pos=()
nvim_file=$(nvim_current_file)
if [ -n "$nvim_file" ]; then
  rel=${nvim_file#"$top"/}
  if [ "$rel" != "$nvim_file" ]; then
    n=$(list_files | awk -v f="$rel" '{ p = substr($0, 4) } p == f { print NR; exit }')
    if [ -n "$n" ]; then
      start_pos=(--bind="load:pos($n)")
    else
      header+=$'\n'"nvim: $(basename "$rel") has no changes"
    fi
  fi
fi

list_files | fzf \
  --ansi --no-sort --layout=reverse \
  --header="$header" --header-first \
  --border=rounded --border-label-pos=0:bottom \
  --border-label=" enter open  ·  ctrl-a all files  ·  ctrl-d/u scroll preview  ·  ctrl-/ layout  ·  ctrl-r refresh  ·  esc close " \
  "${start_pos[@]}" \
  --prompt='files> ' \
  --nth=2.. \
  --preview="'$self' --preview {1} {2..}" \
  --preview-window='right,70%,border-left' \
  --bind="enter:execute('$self' --open {1} {2..})" \
  --bind="ctrl-a:execute('$self' --all)" \
  --bind="ctrl-d:preview-half-page-down,ctrl-u:preview-half-page-up" \
  --bind="ctrl-/:change-preview-window(up,80%,border-bottom|hidden|right,70%,border-left)" \
  --bind="ctrl-r:reload('$self' --list)"
exit 0
