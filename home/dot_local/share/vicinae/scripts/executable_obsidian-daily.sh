#!/bin/bash
set -euo pipefail

# @raycast.schemaVersion 1
# @raycast.title Obsidian Daily Note (Neovim)
# @raycast.mode silent
# @raycast.icon 📝
# @raycast.description Focus notes on workspace 8, opening today's note when starting Neovim

# Vicinae may start without the login PATH; inherited tools still win.
PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
PATH="$PATH:$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"

# Repeated hotkeys during startup must not create competing windows. macOS
# lockf locks the inherited descriptor; a crashed launcher releases it too.
mkdir -p "$HOME/.cache/vicinae"
exec 9>"$HOME/.cache/vicinae/obsidian-notes.lock"
lockf -s -t 0 9 || {
  status=$?
  [[ $status == 75 ]] && exit 0
  exit "$status"
}
# rex may autostart its server, which must not inherit the launch lock.
rex() { command rex "$@" 9>&-; }

# Rex titles windows "<tab> - <session>". Never identify notes by app alone.
session=notes
rex_windows() {
  aerospace list-windows --all --format '%{window-id} %{app-bundle-id} %{window-title}' --json |
    jq -c '[.[] | select(."app-bundle-id" == "com.superlogical.rex")]'
}
notes_window() {
  rex_windows | jq -r 'first(.[] | select(."window-title" | test("(^| - )notes$")) | ."window-id") // empty'
}
focus_window() {
  aerospace move-node-to-workspace --window-id "$1" 8-notes
  aerospace focus --window-id "$1"
}
session_ids() {
  rex ls --json | jq -c '[.sessions[].session_id]'
}

# Do not change the notes view or type into the editor when returning to it.
window=$(notes_window)
if [[ -n $window ]]; then
  focus_window "$window"
  exit 0
fi

vault="$HOME/Notes/Obsidian/PKM"
cd "$vault"

# The Rex server keeps the session, and Neovim, after its window closes.
created=false
session_id=$(rex ls --json | jq -r --arg label "$session" 'first(.sessions[] | select(.label == $label) | .session_id) // empty')
if [[ -z $session_id ]]; then
  session_id=$(rex new "$session" -c "$vault" --window notes --json | jq -er .session_id)
  created=true
fi
block=$(rex session inspect "$session_id" --json |
  jq -er '.active_window_id as $active | first(.windows[] | select(.window_id == $active)) | .focused_block_id')

# Start Neovim only from an idle shell, never by typing into a running program.
# Rex starts login shells, so a leading dash means the shell is in front. A new
# session's shell may still be starting.
shell_idle() {
  rex block call -s "$session_id" -b "$block" process |
    jq -e '(.foreground.argv0 // "") | startswith("-")' >/dev/null
}
tries=1
"$created" && tries=30
for ((i = 0; i < tries; i++)); do
  if shell_idle; then
    rex send -s "$session_id" -b "$block" "cd ~/Notes/Obsidian/PKM && nvim -c 'Obsidian today'"
    rex send-key -s "$session_id" -b "$block" enter
    break
  fi
  sleep 0.1
done

# Client actions need the app; launching it can take a few seconds.
if ! rex client ls --json | jq -e 'any(.clients[]; .info.kind? == "app")' >/dev/null; then
  open -a Rex
  for _ in {1..50}; do
    rex client ls --json | jq -e 'any(.clients[]; .info.kind? == "app")' >/dev/null && break
    sleep 0.2
  done
fi

# A new Rex window opens on a throwaway session. Session selection applies to
# the focused window, so focus the new one before showing notes in it.
known_windows=$(rex_windows | jq -c 'map(."window-id")')
known_sessions=$(session_ids)
rex "do" client.window.new >/dev/null
window=
for _ in {1..30}; do
  window=$(rex_windows | jq -r --argjson known "$known_windows" \
    'first(.[] | select(."window-id" as $id | $known | index($id) | not) | ."window-id") // empty')
  [[ -n $window ]] && break
  sleep 0.1
done
if [[ -z $window ]]; then
  echo "A Rex window opened, but AeroSpace could not find it." >&2
  exit 1
fi
aerospace focus --window-id "$window"
rex "do" session.select session_id="$session_id" >/dev/null
throwaway=$(session_ids | jq -r --argjson known "$known_sessions" --arg notes "$session_id" \
  '[.[] | select(. != $notes and (. as $id | $known | index($id) | not))] | if length == 1 then .[0] else empty end')
[[ -n $throwaway ]] && rex kill "$throwaway" >/dev/null
focus_window "$window"
