#!/bin/bash
set -euo pipefail

# AeroSpace may start without the login PATH; inherited tools still win.
PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
PATH="$PATH:$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"

# Rex titles windows "<tab> - <session>"; Alt+N owns the "notes" session.
window=$(aerospace list-windows --all --format '%{window-id} %{app-bundle-id} %{window-title}' --json |
  jq -r 'first(.[] | select(
    ."app-bundle-id" == "com.superlogical.rex" and (."window-title" | test("(^| - )notes$") | not)
  ) | ."window-id") // empty')

if [[ -n $window ]]; then
  aerospace focus --window-id "$window"
  exit 0
fi

# A new Rex window starts its own session, so it never brings notes forward.
# Without a connected app, launching Rex restores its windows instead.
rex "do" client.window.new >/dev/null 2>&1 || open -a Rex
