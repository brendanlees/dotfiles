#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
smb="$repo_root/home/dot_local/bin/executable_smb"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

fake_bin="$tmpdir/bin"
mkdir -p "$fake_bin"
export SMB_CONFIG="$tmpdir/config/shares.json" SMB_BW_ITEM='Example Shares'
export SMB_TEST_LOG="$tmpdir/log" SMB_TEST_MOUNTS="$tmpdir/mounts" SMB_TEST_NOTES="$tmpdir/notes"
export SMB_TEST_URL='smb://example@files.example.invalid/Case%20Files' SMB_TEST_MP='/Volumes/Case Files-1'
export SMB_TEST_VAULT=ok

# Limit the script's PATH so the fallback test cannot discover an installed vault CLI.
for tool in cat dirname jq mkdir mktemp mv rm tr; do
  ln -s "$(command -v "$tool")" "$fake_bin/$tool"
done

cat >"$fake_bin/stub" <<'STUB'
#!/bin/bash
set -eu
cmd=${0##*/}
case $cmd in
  mount) cat "$SMB_TEST_MOUNTS" ;;
  nc)
    [[ $* == '-z -G 2 files.example.invalid 445' ]]
    printf '%s\n' 'nc' >>"$SMB_TEST_LOG"
    ;;
  osascript)
    [[ $# == 7 && $1 == -e && $2 == 'on run argv' && $3 == -e &&
      $4 == 'mount volume (item 1 of argv)' && $5 == -e && $6 == 'end run' && $7 == "$SMB_TEST_URL" ]]
    printf '%s\n' 'osascript' >>"$SMB_TEST_LOG"
    printf '//EXAMPLE@FILES.EXAMPLE.INVALID/cAsE%%20fIlEs on %s (smbfs, nobrowse)\n' "$SMB_TEST_MP" >>"$SMB_TEST_MOUNTS"
    ;;
  diskutil)
    [[ $1 == unmount && ${!#} == "$SMB_TEST_MP" ]]
    printf '%s %s\n' "$cmd" "$*" >>"$SMB_TEST_LOG"
    : >"$SMB_TEST_MOUNTS"
    ;;
  open|yazi)
    [[ $# == 1 && $1 == "$SMB_TEST_MP" ]]
    printf '%s %s\n' "$cmd" "$1" >>"$SMB_TEST_LOG"
    ;;
  fzf)
    while IFS= read -r row; do
      if [[ $row == 'work/Case Files'$'\t''Example files'$'\t'* ]]; then
        printf '\n%s\n' "$row"
        exit
      fi
    done
    exit 1
    ;;
  rbw)
    if [[ $* == unlocked ]]; then
      [[ $SMB_TEST_VAULT != locked ]]
    else
      [[ $# == 4 && $1 == get && $2 == --raw && $3 == -- && $4 == "$SMB_BW_ITEM" ]]
      printf '%s\n' rbw >>"$SMB_TEST_LOG"
      jq -n --rawfile notes "$SMB_TEST_NOTES" '{name: "Example Shares", notes: $notes, data: "SecureNote"}'
      [[ $SMB_TEST_VAULT != failed ]]
    fi
    ;;
  bw)
    [[ $# == 5 && $1 == get && $2 == notes && $3 == --raw && $4 == -- && $5 == "$SMB_BW_ITEM" ]]
    printf '%s\n' bw >>"$SMB_TEST_LOG"
    cat "$SMB_TEST_NOTES"
    [[ $SMB_TEST_VAULT != failed ]]
    ;;
  *) exit 64 ;;
esac
STUB
chmod +x "$fake_bin/stub"
for cmd in mount nc osascript diskutil open yazi fzf rbw bw; do
  ln -s stub "$fake_bin/$cmd"
done

run_smb() { PATH="$fake_bin" "$smb" "$@"; }
expect_failure() {
  if run_smb "$@" >"$tmpdir/output" 2>&1; then
    echo "expected failure: smb $*" >&2
    exit 1
  fi
}

cat >"$tmpdir/valid.json" <<'JSON'
{
  "open_with": "finder",
  "shares": [
    {"name":"work/Case Files", "group":"Example files", "url":"smb://example@files.example.invalid/Case%20Files"},
    {"name":"archive/Case Files", "group":"Example archive", "url":"smb://archive.example.invalid/Case%20Files"}
  ]
}
JSON
cp "$tmpdir/valid.json" "$SMB_TEST_NOTES"
: >"$SMB_TEST_LOG"
run_smb sync
[[ $(cat "$SMB_TEST_LOG") == rbw ]]
[[ $(jq -cS . "$SMB_CONFIG") == "$(jq -cS . "$SMB_TEST_NOTES")" ]]
[[ $(run_smb names) == $'work/Case Files\narchive/Case Files' ]]
cp "$SMB_CONFIG" "$tmpdir/before"

# The vault can fail after writing stdout. Neither that nor a locked vault may change the config.
for mode in locked failed; do
  SMB_TEST_VAULT=$mode expect_failure sync
  cmp "$tmpdir/before" "$SMB_CONFIG"
done
printf 'NOT_JSON_DO_NOT_LOG' >"$SMB_TEST_NOTES"
expect_failure sync
cmp "$tmpdir/before" "$SMB_CONFIG"
if grep -q 'NOT_JSON_DO_NOT_LOG' "$tmpdir/output"; then exit 1; fi

# With rbw absent, consume raw Notes rather than the full Bitwarden item.
rm "$fake_bin/rbw"
jq '.open_with = "none"' "$tmpdir/valid.json" >"$SMB_TEST_NOTES"
: >"$SMB_TEST_LOG"
run_smb sync
[[ $(cat "$SMB_TEST_LOG") == bw ]]
[[ $(jq -r .open_with "$SMB_CONFIG") == none ]]

# Refuse passwords from either a local config or a vault note before accessing a share.
jq '.shares[0].url |= sub("example@"; "example:DO_NOT_LOG@")' "$tmpdir/valid.json" >"$tmpdir/password.json"
cp "$tmpdir/password.json" "$SMB_TEST_NOTES"
cp "$SMB_CONFIG" "$tmpdir/before"
expect_failure sync
cmp "$tmpdir/before" "$SMB_CONFIG"
if grep -q 'DO_NOT_LOG' "$tmpdir/output"; then exit 1; fi
: >"$SMB_TEST_LOG"
SMB_CONFIG="$tmpdir/password.json" expect_failure mount 'work/Case Files'
if grep -q 'DO_NOT_LOG' "$tmpdir/output"; then exit 1; fi
[[ ! -s $SMB_TEST_LOG ]]
cp "$tmpdir/valid.json" "$SMB_CONFIG"

# Different spelling and login, same share. Another host with the same share name stays separate.
printf '//OTHER@FILES.EXAMPLE.INVALID/cAsE fIlEs on %s (smbfs, nobrowse)\n' "$SMB_TEST_MP" >"$SMB_TEST_MOUNTS"
printf '%s\n' '//archive.example.invalid/Case Files on /Volumes/Not SMB (nfs)' >>"$SMB_TEST_MOUNTS"
expected=$(printf 'work/Case Files\tExample files\tmounted\t%s\narchive/Case Files\tExample archive\tunmounted' "$SMB_TEST_MP")
[[ $(run_smb ls) == "$expected" ]]
[[ $(run_smb mount 'work/Case Files') == "$SMB_TEST_MP" ]]
run_smb open --yazi 'work/Case Files'
run_smb umount -f 'work/Case Files'
run_smb umount 'work/Case Files' # Idempotent.
run_smb # Enter mounts, then opens with the config default.
run_smb # Enter on the same share unmounts instead.
expected=$(printf 'yazi %s\ndiskutil unmount force %s\nnc\nosascript\nopen %s\ndiskutil unmount %s' \
  "$SMB_TEST_MP" "$SMB_TEST_MP" "$SMB_TEST_MP" "$SMB_TEST_MP")
[[ $(cat "$SMB_TEST_LOG") == "$expected" ]]
