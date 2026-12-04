#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
source_root="$repo_root/home"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

chezmoi data --source "$repo_root" --format json >"$tmpdir/data.json"

# Exercise theme switching through real chezmoi, with no access to live apps.
fixture="$tmpdir/source"
home="$tmpdir/home"
mkdir -p "$fixture/.chezmoidata" "$fixture/.chezmoitemplates" \
  "$fixture/.chezmoiscripts/darwin" "$fixture/dot_config/borders" "$tmpdir/bin" "$home"
mkdir -p "$home/.config/chezmoi-theme"
cat >"$home/.config/chezmoi-theme/obsidian-sync" <<'SCRIPT'
#!/bin/sh
printf '%s\n' "$@" >"$HOME/obsidian-sync-args"
SCRIPT
chmod +x "$home/.config/chezmoi-theme/obsidian-sync"
# Two synthetic choices keep picker tests independent of the theme inventory.
python3 - "$tmpdir/data.json" "$fixture/.chezmoidata/themes.yml" <<'PY'
import json
import sys
from pathlib import Path
sample = next(iter(json.loads(Path(sys.argv[1]).read_text())["themes"].values()))
Path(sys.argv[2]).write_text("themes:\n" + "".join(
    f"  {name}:\n    {json.dumps(sample)}\n" for name in ("first", "second")
))
PY
printf 'theme: first\n' >"$fixture/.chezmoidata/defaults.yml"
cp "$fixture/.chezmoidata/defaults.yml" "$tmpdir/defaults.before"
cp "$source_root/dot_config/borders/executable_bordersrc.tmpl" "$fixture/dot_config/borders/"
cp "$source_root/.chezmoitemplates/pi-theme.json.tmpl" \
  "$source_root/.chezmoitemplates/claude-theme.json.tmpl" \
  "$source_root/.chezmoitemplates/private-harness-ready.tmpl" "$fixture/.chezmoitemplates/"
cp "$source_root/.chezmoiscripts/run_onchange_after_configure-pi-theme.py.tmpl" \
  "$source_root/.chezmoiscripts/run_onchange_after_configure-claude-theme.py.tmpl" "$fixture/.chezmoiscripts/"
printf '{{ .theme }}\n' >"$fixture/dot_config/active-theme.tmpl"
cat >"$fixture/.chezmoiscripts/run_after_00-install-tools.sh" <<'SCRIPT'
#!/bin/sh
printf 'unexpected tool install\n' >"$HOME/tools-ran"
exit 99
SCRIPT
cat >"$fixture/.chezmoiexternal.toml" <<EXTERNAL
["external.txt"]
type = "file"
url = "file://$tmpdir/must-not-be-fetched"
EXTERNAL
printf '[data]\npersonal = true\nheadless = false\n' >"$tmpdir/config.toml"
chezmoi_bin=$(command -v chezmoi)
bash_bin=$(command -v bash)
cat >"$tmpdir/bin/chezmoi" <<'WRAPPER'
#!/bin/sh
if [ "$1" = source-path ]; then
  echo 'unexpected source-path lookup in theme picker' >&2
  exit 99
fi
if [ "$1" = apply ]; then
  printf '%s\n' "$*" >>"$HOME/apply-calls"
fi
exec "$REAL_CHEZMOI" --config "$TEST_CONFIG" --destination "$HOME" \
  --persistent-state "$HOME/state.boltdb" --cache "$HOME/cache" \
  --override-data '{"chezmoi":{"os":"darwin"}}' "$@"
WRAPPER
cat >"$tmpdir/bin/pgrep" <<'PGREP'
#!/bin/sh
[ "$2" = borders ] && [ -f "$HOME/borders-running" ]
PGREP
# Never let a regression send a real signal from the fixture.
cat >"$tmpdir/bin/pkill" <<'PKILL'
#!/bin/sh
touch "$HOME/unexpected-signal"
PKILL
chmod +x "$tmpdir/bin/pkill"
cat >"$tmpdir/bin/borders" <<'BORDERS'
#!/bin/sh
printf '%s\n' "$@" >"$HOME/borders-args"
BORDERS
chmod +x "$tmpdir/bin/chezmoi" "$tmpdir/bin/pgrep" "$tmpdir/bin/borders"

# Local remotes and an isolated Git config keep publish tests offline.
profile="$tmpdir/profile checkout"
portfolio="$tmpdir/portfolio checkout"
profile_remote="$tmpdir/profile.git"
portfolio_remote="$tmpdir/portfolio.git"
fixture_git() {
  HOME="$home" GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git "$@"
}
init_publish_repo() {
  fixture_git init -q --initial-branch=main "$1"
  fixture_git init -q --bare --initial-branch=main "$2"
  fixture_git -C "$1" config user.name 'Theme fixture'
  fixture_git -C "$1" config user.email theme@example.test
  fixture_git -C "$1" remote add origin "$2"
}
seed_publish_repo() {
  fixture_git -C "$1" add .
  fixture_git -C "$1" commit -qm seed
  fixture_git -C "$1" push -q origin main
}
init_publish_repo "$profile" "$profile_remote"
printf '%s\n' '{"tagline":"fixture profile"}' >"$profile/card.json"
printf '<img src="./whoami.svg" alt="stale">\n' >"$profile/README.md"
printf '<svg>old profile</svg>\n' >"$profile/whoami.svg"
seed_publish_repo "$profile"
printf '<svg>local render to replace</svg>\n' >"$profile/whoami.svg"
init_publish_repo "$portfolio" "$portfolio_remote"
mkdir -p "$portfolio/src/styles" "$portfolio/src/data" "$portfolio/public"
printf '/* old theme */\n' >"$portfolio/src/styles/themes.css"
printf '{"active":"old"}\n' >"$portfolio/src/data/themes.json"
printf '{"scripts":{"sync-theme":"fixture"}}\n' >"$portfolio/package.json"
seed_publish_repo "$portfolio"
profile_base=$(fixture_git -C "$profile_remote" rev-parse main)
portfolio_base=$(fixture_git -C "$portfolio_remote" rev-parse main)

cat >"$tmpdir/bin/cz-profile-card" <<'CARD'
#!/bin/sh
set -eu
[ "$#" -eq 3 ] && [ "$1" = --card ] && [ "$2" = "$THEME_PROFILE_REPO/card.json" ] &&
  [ "$3" = "$THEME_PROFILE_REPO/whoami.svg" ] && [ -s "$2" ] || exit 97
key=$(cat "$HOME/.config/active-theme")
printf 'profile %s\n' "$key" >>"$HOME/publish-renders"
printf '<svg>%s profile</svg>\n' "$key" >"$3"
printf '<img src="./whoami.svg" alt="fixture profile">\n' >"$THEME_PROFILE_REPO/README.md"
CARD
cat >"$tmpdir/bin/bun" <<'BUN'
#!/bin/sh
set -eu
[ "$#" -eq 2 ] && [ "$1" = run ] && [ "$2" = sync-theme ] &&
  [ "$PWD" = "$THEME_PORTFOLIO_REPO" ] && [ -s package.json ] || exit 97
key=$(awk -F'[:[:space:]"]+' '/^theme:/ {print $2; exit}' "$CHEZMOI_SOURCE_DIR/.chezmoidata/local.yml")
printf 'portfolio %s\n' "$key" >>"$HOME/publish-renders"
printf '/* %s theme */\n' "$key" >src/styles/themes.css
printf '{"active":"%s"}\n' "$key" >src/data/themes.json
printf '<svg>%s favicon</svg>\n' "$key" >public/favicon.svg
BUN
chmod +x "$tmpdir/bin/cz-profile-card" "$tmpdir/bin/bun"

runner=()
python_bin=$(command -v python3)
run_theme() {
  HOME="$home" USER=fixture PATH="$tmpdir/bin:/usr/bin:/bin" \
    PI_AGENT_DIR="$home/.pi/agent" CLAUDE_CONFIG_DIR="$home/.claude" CHEZMOI_SOURCE_DIR="$fixture" \
    REAL_CHEZMOI="$chezmoi_bin" TEST_CONFIG="$tmpdir/config.toml" \
    THEME_PROFILE_REPO="$profile" THEME_PORTFOLIO_REPO="$portfolio" \
    GIT_ALLOW_PROTOCOL=file GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    "${runner[@]}" "$bash_bin" "$source_root/dot_local/bin/executable_theme" "$@"
}

# Give stdin a real TTY without relying on platform-specific script(1) flags.
run_theme_tty() {
  local runner=("$python_bin" -c '
import os, pty, subprocess, sys
master, slave = pty.openpty()
try:
    os.write(master, (sys.argv[1] + "\n").encode())
    sys.exit(subprocess.call(sys.argv[2:], stdin=slave))
finally:
    os.close(master)
    os.close(slave)
' "$1")
  shift
  run_theme "$@"
}

[[ $(run_theme --current) == first ]]
grep -Fxq '  first (active)' <<<"$(run_theme --list)"
run_theme second >"$tmpdir/switch.log" 2>&1 || {
    cat "$tmpdir/switch.log" >&2
    exit 1
  }

[[ ! -e "$home/borders-args" ]]
grep -Fxq second "$home/.config/active-theme"
grep -Fxq "$home/.config/chezmoi-theme/obsidian.css" "$home/obsidian-sync-args"
jq -e '.vars.activeTheme == "second"' "$home/.pi/agent/themes/chezmoi.json" >/dev/null
jq -e '.name == "chezmoi (second)"' "$home/.claude/themes/chezmoi.json" >/dev/null
[[ ! -e "$home/tools-ran" && ! -e "$home/external.txt" ]]
[[ ! -e "$home/publish-renders" && ! -e "$profile/.git/FETCH_HEAD" && ! -e "$portfolio/.git/FETCH_HEAD" ]]
grep -Fxq '<svg>local render to replace</svg>' "$profile/whoami.svg"
echo 'theme switches without publishing or tool/external updates and invokes the optional Obsidian adapter'

# A controlled picker keeps this test non-interactive and away from live apps.
cat >"$tmpdir/bin/fzf" <<'PICKER'
#!/bin/sh
cat >"$HOME/picker-input"
printf '%s\n' "$@" >"$HOME/picker-args"
cat "$HOME/picker-choice"
exit "$(cat "$HOME/picker-status")"
PICKER
chmod +x "$tmpdir/bin/fzf"
printf 'unrelated: preserved\n' >>"$fixture/.chezmoidata/local.yml"
printf 'first\n' >"$home/picker-choice"
printf '0\n' >"$home/picker-status"
touch "$home/borders-running"
run_theme >"$tmpdir/picker.log" 2>&1 || {
  cat "$tmpdir/picker.log" >&2
  exit 1
}
[[ -s "$home/borders-args" && ! -e "$home/unexpected-signal" ]]
grep -Fxq first "$home/picker-input"
grep -Fxq second "$home/picker-input"
grep -Fxq 'Select theme (current: second)' "$home/picker-args"
[[ $(run_theme --current) == first ]]
grep -Fxq first "$home/.config/active-theme"
grep -Fxq 'unrelated: preserved' "$fixture/.chezmoidata/local.yml"
cmp "$tmpdir/defaults.before" "$fixture/.chezmoidata/defaults.yml"
[[ ! -e "$home/tools-ran" && ! -e "$home/external.txt" ]]

# Cancellation must not write even if the picker emitted a valid theme first.
cp "$fixture/.chezmoidata/local.yml" "$tmpdir/local-before.yml"
cp "$home/apply-calls" "$tmpdir/apply-before"
printf 'second\n' >"$home/picker-choice"
printf '130\n' >"$home/picker-status"
status=0
run_theme >"$tmpdir/cancel.log" 2>&1 || status=$?
[[ $status == 130 ]]
cmp "$tmpdir/local-before.yml" "$fixture/.chezmoidata/local.yml"
cmp "$tmpdir/apply-before" "$home/apply-calls"

# Empty or invalid selections also leave the overlay and apply state untouched.
printf '0\n' >"$home/picker-status"
for choice in '' not-a-theme; do
  printf '%s\n' "$choice" >"$home/picker-choice"
  if run_theme >"$tmpdir/invalid.log" 2>&1; then
    echo "unexpected success for picker choice '$choice'" >&2
    exit 1
  fi
  cmp "$tmpdir/local-before.yml" "$fixture/.chezmoidata/local.yml"
  cmp "$tmpdir/apply-before" "$home/apply-calls"
done
run_theme first >"$tmpdir/unchanged.log" 2>&1
cmp "$tmpdir/apply-before" "$home/apply-calls"
echo 'theme picker, local overlay and cancellation safety ok'

run_theme --help >"$tmpdir/help.log"
if run_theme --publish </dev/null >"$tmpdir/notty.log" 2>&1; then
  echo 'publish accepted non-interactive stdin' >&2
  exit 1
fi
grep -Fq 'requires a terminal on stdin' "$tmpdir/notty.log"

# A refusal in the second checkout stops the whole operation, including the local switch.
printf 'keep this file\n' >"$portfolio/draft.txt"
if run_theme_tty y second --publish >"$tmpdir/refused.log" 2>&1; then
  echo 'publish accepted an unrelated untracked file' >&2
  exit 1
fi
grep -Fq "$portfolio: unrelated changes" "$tmpdir/refused.log"
grep -Fq '?? draft.txt' "$tmpdir/refused.log"
cmp "$tmpdir/local-before.yml" "$fixture/.chezmoidata/local.yml"
cmp "$tmpdir/apply-before" "$home/apply-calls"
[[ ! -e "$home/publish-renders" ]]
[[ $(fixture_git -C "$profile" rev-parse HEAD) == "$profile_base" ]]
[[ $(fixture_git -C "$portfolio" rev-parse HEAD) == "$portfolio_base" ]]
[[ $(fixture_git -C "$profile_remote" rev-parse main) == "$profile_base" ]]
[[ $(fixture_git -C "$portfolio_remote" rev-parse main) == "$portfolio_base" ]]
grep -Fxq '<svg>local render to replace</svg>' "$profile/whoami.svg"
grep -Fxq 'keep this file' "$portfolio/draft.txt"
rm "$portfolio/draft.txt"

assert_publish_commit() {
  local checkout=$1 remote=$2 base=$3 key=$4
  shift 4
  [[ $(fixture_git -C "$checkout" rev-parse HEAD) == "$(fixture_git -C "$remote" rev-parse main)" ]]
  [[ $(fixture_git -C "$remote" rev-parse main^) == "$base" ]]
  [[ $(fixture_git -C "$remote" log -1 --format=%B main) == "theme: $key" ]]
  diff -u <(printf '%s\n' "$@" | sort) \
    <(fixture_git -C "$remote" diff-tree --no-commit-id --name-only -r main | sort)
  [[ -z $(fixture_git -C "$checkout" status --porcelain) ]]
}

# Bare --publish keeps the applied theme and includes the pre-existing SVG change.
run_theme_tty y --publish >"$tmpdir/publish.log" 2>&1 || { cat "$tmpdir/publish.log" >&2; exit 1; }
cmp "$tmpdir/local-before.yml" "$fixture/.chezmoidata/local.yml"
cmp "$tmpdir/apply-before" "$home/apply-calls"
assert_publish_commit "$profile" "$profile_remote" "$profile_base" first README.md whoami.svg
assert_publish_commit "$portfolio" "$portfolio_remote" "$portfolio_base" first public/favicon.svg src/data/themes.json src/styles/themes.css
grep -Fxq '<svg>first profile</svg>' <<<"$(fixture_git -C "$profile_remote" show main:whoami.svg)"
jq -e '.active == "first"' <<<"$(fixture_git -C "$portfolio_remote" show main:src/data/themes.json)" >/dev/null

# Switching with --publish refreshes the installed palette before running the renderers.
profile_base=$(fixture_git -C "$profile_remote" rev-parse main)
portfolio_base=$(fixture_git -C "$portfolio_remote" rev-parse main)
run_theme_tty y --publish second >"$tmpdir/switch-publish.log" 2>&1 || { cat "$tmpdir/switch-publish.log" >&2; exit 1; }
assert_publish_commit "$profile" "$profile_remote" "$profile_base" second whoami.svg
assert_publish_commit "$portfolio" "$portfolio_remote" "$portfolio_base" second public/favicon.svg src/data/themes.json src/styles/themes.css
grep -Fxq '<svg>second profile</svg>' <<<"$(fixture_git -C "$profile_remote" show main:whoami.svg)"
jq -e '.active == "second"' <<<"$(fixture_git -C "$portfolio_remote" show main:src/data/themes.json)" >/dev/null

profile_base=$(fixture_git -C "$profile_remote" rev-parse main)
portfolio_base=$(fixture_git -C "$portfolio_remote" rev-parse main)

# A clean checkout with an unrelated unpushed commit must also refuse before switching.
ahead="$tmpdir/ahead checkout"
fixture_git clone -q "$portfolio_remote" "$ahead"
printf 'keep this commit local\n' >"$ahead/draft.txt"
fixture_git -C "$ahead" add draft.txt
fixture_git -C "$ahead" -c user.name='Theme fixture' -c user.email=theme@example.test commit -qm 'Unrelated local work'
ahead_head=$(fixture_git -C "$ahead" rev-parse HEAD)
[[ $(fixture_git -C "$ahead" rev-parse HEAD^) == "$portfolio_base" ]]
cp "$fixture/.chezmoidata/local.yml" "$tmpdir/ahead-local-before.yml"
cp "$home/apply-calls" "$tmpdir/ahead-apply-before"
cp "$home/publish-renders" "$tmpdir/ahead-renders-before"
if portfolio="$ahead" run_theme_tty y first --publish >"$tmpdir/ahead-refused.log" 2>&1; then
  echo 'publish accepted a checkout ahead of origin/main' >&2
  exit 1
fi
grep -Fq "$ahead: local main must match origin/main exactly" "$tmpdir/ahead-refused.log"
cmp "$tmpdir/ahead-local-before.yml" "$fixture/.chezmoidata/local.yml"
cmp "$tmpdir/ahead-apply-before" "$home/apply-calls"
cmp "$tmpdir/ahead-renders-before" "$home/publish-renders"
[[ $(fixture_git -C "$ahead" rev-parse HEAD) == "$ahead_head" ]]
[[ -z $(fixture_git -C "$ahead" status --porcelain) ]]
[[ $(fixture_git -C "$profile" rev-parse HEAD) == "$profile_base" ]]
[[ $(fixture_git -C "$profile_remote" rev-parse main) == "$profile_base" ]]
[[ $(fixture_git -C "$portfolio_remote" rev-parse main) == "$portfolio_base" ]]

run_theme_tty n first --publish >"$tmpdir/declined.log" 2>&1 || { cat "$tmpdir/declined.log" >&2; exit 1; }
grep -Fq 'rendered files left uncommitted' "$tmpdir/declined.log"
for checkout in "$profile" "$portfolio"; do
  fixture_git -C "$checkout" diff --cached --quiet
  [[ -n $(fixture_git -C "$checkout" status --porcelain) ]]
done
[[ $(fixture_git -C "$profile" rev-parse HEAD) == "$profile_base" ]]
[[ $(fixture_git -C "$portfolio" rev-parse HEAD) == "$portfolio_base" ]]
[[ $(fixture_git -C "$profile_remote" rev-parse main) == "$profile_base" ]]
[[ $(fixture_git -C "$portfolio_remote" rev-parse main) == "$portfolio_base" ]]
echo 'publish refuses non-TTY, dirty checkouts and unpushed commits, commits only generated files, and leaves declined renders unstaged'

if [[ ${THEME_TEST_SHOW_PUBLISH:-} == 1 ]]; then
  printf '\n$ theme --help\n'
  cat "$tmpdir/help.log"
  printf '\n$ theme --publish\n'
  cat "$tmpdir/publish.log"
fi
