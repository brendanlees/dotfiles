#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
aliases_file="$repo_root/home/dot_config/zsh/exact_private_aliases.d/chezmoi.zsh.tmpl"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

fake_bin="$tmpdir/bin"
fixture_source="$tmpdir/source"
bw_log="$tmpdir/bw.log"
chezmoi_log="$tmpdir/chezmoi.log"
refresh_log="$tmpdir/refresh.log"
mkdir -p "$fake_bin"
for tool in zsh bash git jq wc; do ln -s "$(command -v "$tool")" "$fake_bin/$tool"; done
git init --quiet "$fixture_source"

cat >"$fake_bin/bw" <<'BW'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "${BW_LOG:?}"
case "$*" in
  'status --raw')
    printf '{"status":"%s"}\n' "${FAKE_BW_STATUS:-unlocked}"
    ;;
  'unlock --raw')
    case "${FAKE_BW_UNLOCK:-ok}" in
      fail) exit 1 ;;
      empty) ;;
      *) printf 'fixture-session\n' ;;
    esac
    ;;
  *)
    echo "unexpected bw invocation: $*" >&2
    exit 64
    ;;
esac
BW
chmod +x "$fake_bin/bw"

cat >"$fake_bin/chezmoi" <<'CHEZMOI'
#!/usr/bin/env bash
set -euo pipefail

printf '%s|%s\n' "$*" "${BW_SESSION-<unset>}" >> "${CHEZMOI_LOG:?}"
case "${1-}" in
  source-path)
    printf '%s\n' "${CHEZMOI_SOURCE:?}"
    ;;
  purge|init)
    ;;
  *)
    echo "unexpected chezmoi invocation: $*" >&2
    exit 64
    ;;
esac
CHEZMOI
chmod +x "$fake_bin/chezmoi"

# shellcheck disable=SC2016 # Expanded by the isolated zsh process, not bash.
printf 'yes\n' | env -u BW_SESSION \
  PATH="$fake_bin" \
  ALIASES_FILE="$aliases_file" \
  BW_LOG="$bw_log" \
  CHEZMOI_LOG="$chezmoi_log" \
  CHEZMOI_SOURCE="$fixture_source" \
  zsh -fc '
    alias bw=false  # Interactive aliases must not intercept session handling.
    source "$ALIASES_FILE"
    cz-bw-r
    if [[ -n "${BW_SESSION-}" ]]; then
      print -u2 "cz-bw-r leaked BW_SESSION into the caller"
      exit 1
    fi
  '

[[ $(<"$bw_log") == 'unlock --raw' ]]
[[ $(wc -l <"$chezmoi_log" | tr -d '[:space:]') == 3 ]]
grep -Fxq "source-path|fixture-session" "$chezmoi_log"
grep -Fxq "purge --force|fixture-session" "$chezmoi_log"
grep -Fxq "init --apply brendanlees|fixture-session" "$chezmoi_log"

cat >"$fake_bin/rbw" <<'RBW'
#!/bin/sh
[ "$*" = unlock ] && [ -z "${FAIL_UNLOCK:-}" ]
RBW
chmod +x "$fake_bin/rbw"
: > "$bw_log"
: > "$chezmoi_log"
export BW_LOG="$bw_log" CHEZMOI_LOG="$chezmoi_log" CHEZMOI_SOURCE="$fixture_source"
# shellcheck disable=SC2016 # The child zsh expands its positional argument.
env -u BW_SESSION PATH="$fake_bin" zsh -fc '
  source "$1"
  cz-bw-init --apply fixture || exit 1
  FAIL_UNLOCK=1 cz-bw-r && exit 1
  exit 0
' zsh "$aliases_file"
[[ ! -s "$bw_log" ]]
[[ $(<"$chezmoi_log") == 'init --apply fixture|<unset>' ]]

# cz-ssh-refresh unlocks a locked official CLI and hands the session to the child only.
cat >"$fake_bin/cz-ssh-refresh" <<'REFRESH'
#!/usr/bin/env bash
printf '%s|%s\n' "$*" "${BW_SESSION-<unset>}" >> "${REFRESH_LOG:?}"
REFRESH
chmod +x "$fake_bin/cz-ssh-refresh"
export REFRESH_LOG="$refresh_log"

: > "$bw_log"
: > "$refresh_log"
# shellcheck disable=SC2016 # The child zsh expands its positional argument.
env -u BW_SESSION PATH="$fake_bin" FAKE_BW_STATUS=locked zsh -fc '
  alias bw=false  # The wrapper must not depend on the interactive alias.
  source "$1"
  cz-ssh-refresh --fail
  [[ -z "${BW_SESSION-}" ]] || exit 1
' zsh "$aliases_file"
[[ $(<"$bw_log") == $'status --raw\nunlock --raw' ]]
grep -Fxq -- '--fail|fixture-session' "$refresh_log"

: > "$bw_log"
: > "$refresh_log"
# shellcheck disable=SC2016 # The child zsh expands its positional argument.
env -u BW_SESSION PATH="$fake_bin" FAKE_BW_STATUS=unlocked zsh -fc '
  source "$1"
  cz-ssh-refresh --fail
' zsh "$aliases_file"
[[ $(<"$bw_log") == 'status --raw' ]]
grep -Fxq -- '--fail|<unset>' "$refresh_log"

for unlock_mode in fail empty; do
  : > "$refresh_log"
  # shellcheck disable=SC2016 # The child zsh expands its positional argument.
  env -u BW_SESSION PATH="$fake_bin" FAKE_BW_STATUS=locked FAKE_BW_UNLOCK="$unlock_mode" zsh -fc '
    source "$1"
    cz-ssh-refresh && exit 1
    exit 0
  ' zsh "$aliases_file"
  [[ ! -s "$refresh_log" ]]
done

echo 'Bitwarden helpers select the client, stop before purge on unlock failure, and unlock locked CLIs for cz-ssh-refresh'
