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
export SMB_TEST_DEFAULT_URL='smb://archive.example.invalid/Case%20Files' SMB_TEST_DEFAULT_MP='/Volumes/Archive Files'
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
    [[ $* == '-z -G 2 files.example.invalid 445' || $* == '-z -G 2 archive.example.invalid 445' ]]
    printf '%s\n' 'nc' >>"$SMB_TEST_LOG"
    ;;
  osascript)
    case ${!#} in
      "$SMB_TEST_URL")
        [[ $# == 4 && $1 == -l && $2 == JavaScript && $3 == - ]]
        cat >/dev/null
        printf '%s\n' 'NetFS' >>"$SMB_TEST_LOG"
        case ${SMB_TEST_MOUNT_RESULT:-ok} in
          ok) login=EXAMPLE ;;
          wrong-user) login=UNEXPECTED ;;
          failed) printf '%s\n' "$SMB_TEST_URL" >&2; exit 1 ;;
        esac
        printf '//%s@FILES.EXAMPLE.INVALID/cAsE%%20fIlEs on %s (smbfs, nobrowse)\n' "$login" "$SMB_TEST_MP" >>"$SMB_TEST_MOUNTS"
        ;;
      "$SMB_TEST_DEFAULT_URL")
        [[ $1 == -e ]]
        printf '%s\n' 'default mount' >>"$SMB_TEST_LOG"
        printf '//selected@archive.example.invalid/Case Files on %s (smbfs)\n' "$SMB_TEST_DEFAULT_MP" >>"$SMB_TEST_MOUNTS"
        ;;
      *) exit 64 ;;
    esac
    ;;
  diskutil)
    [[ $1 == unmount && ${!#} == "$SMB_TEST_MP" ]]
    printf '%s %s\n' "$cmd" "$*" >>"$SMB_TEST_LOG"
    remaining=''
    while IFS= read -r line; do
      if [[ $line != *" on $SMB_TEST_MP (smbfs,"* ]]; then remaining+="$line"$'\n'; fi
    done <"$SMB_TEST_MOUNTS"
    printf '%s' "$remaining" >"$SMB_TEST_MOUNTS"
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
    {"name":"team/Shared Files", "group":"Example team", "url":"smb://other@files.example.invalid/Shared%20Files"},
    {"name":"archive/Case Files", "group":"Example archive", "url":"smb://archive.example.invalid/Case%20Files"}
  ]
}
JSON
cp "$tmpdir/valid.json" "$SMB_TEST_NOTES"
: >"$SMB_TEST_LOG"
run_smb sync
[[ $(cat "$SMB_TEST_LOG") == rbw ]]
[[ $(jq -cS . "$SMB_CONFIG") == "$(jq -cS . "$SMB_TEST_NOTES")" ]]
[[ $(run_smb names) == $'work/Case Files\nteam/Shared Files\narchive/Case Files' ]]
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

# A second login already has two shares mounted on the same server.
printf '%s\n' \
  '//OTHER@FILES.EXAMPLE.INVALID/cAsE fIlEs on /Volumes/Case Files (smbfs, nobrowse)' \
  '//OTHER@files.example.invalid/Shared Files on /Volumes/Shared Files (smbfs)' \
  '//archive.example.invalid/Case Files on /Volumes/Not SMB (nfs)' >"$SMB_TEST_MOUNTS"
cp "$SMB_TEST_MOUNTS" "$tmpdir/other-mounts"
other_rows=$'team/Shared Files\tExample team\tmounted\t/Volumes/Shared Files\narchive/Case Files\tExample archive\tunmounted'
[[ $(run_smb ls) == $'work/Case Files\tExample files\tunmounted\n'"$other_rows" ]]
run_smb umount -f 'work/Case Files'
[[ ! -s $SMB_TEST_LOG ]]
cmp "$tmpdir/other-mounts" "$SMB_TEST_MOUNTS"

# Neither a native error nor a successful return with the wrong user may open a volume.
SMB_TEST_MOUNT_RESULT=failed expect_failure open --finder 'work/Case Files'
[[ $(<"$tmpdir/output") == 'smb: mount failed' ]]
SMB_TEST_MOUNT_RESULT=wrong-user expect_failure open --finder 'work/Case Files'
[[ $(<"$tmpdir/output") == 'smb: macOS did not report a matching SMB mount' ]]
[[ $(<"$SMB_TEST_LOG") == $'nc\nNetFS\nnc\nNetFS' ]]
cp "$tmpdir/other-mounts" "$SMB_TEST_MOUNTS"
: >"$SMB_TEST_LOG"

run_smb # Enter mounts and opens the named share without touching the other user.
[[ $(run_smb ls) == $'work/Case Files\tExample files\tmounted\t'"$SMB_TEST_MP"$'\n'"$other_rows" ]]
[[ $(run_smb mount 'work/Case Files') == "$SMB_TEST_MP" ]]
run_smb open --yazi 'work/Case Files'
run_smb umount -f 'work/Case Files'
run_smb umount 'work/Case Files' # Idempotent.
run_smb # Enter mounts and opens again.
run_smb # Enter on the same share unmounts instead.
expected=$(printf 'nc\nNetFS\nopen %s\nyazi %s\ndiskutil unmount force %s\nnc\nNetFS\nopen %s\ndiskutil unmount %s' \
  "$SMB_TEST_MP" "$SMB_TEST_MP" "$SMB_TEST_MP" "$SMB_TEST_MP" "$SMB_TEST_MP")
[[ $(<"$SMB_TEST_LOG") == "$expected" ]]
cmp "$tmpdir/other-mounts" "$SMB_TEST_MOUNTS"

# A default URL still uses native default authentication and accepts one matching account.
: >"$SMB_TEST_LOG"
[[ $(run_smb mount 'archive/Case Files') == "$SMB_TEST_DEFAULT_MP" ]]
[[ $(run_smb mount 'archive/Case Files') == "$SMB_TEST_DEFAULT_MP" ]]
[[ $(<"$SMB_TEST_LOG") == $'nc\ndefault mount' ]]

# The same default entry is ambiguous across accounts; named entries are ambiguous within one account.
: >"$SMB_TEST_LOG"
printf '%s\n' '//other@archive.example.invalid/Case Files on /Volumes/Other Archive (smbfs)' >>"$SMB_TEST_MOUNTS"
expect_failure umount 'archive/Case Files'
grep -q 'more than one mount matches this share' "$tmpdir/output"
printf '%s\n' \
  '//EXAMPLE@files.example.invalid/Case Files on /Volumes/Example Files (smbfs)' \
  '//example@files.example.invalid/Case%20Files on /Volumes/Example Files-1 (smbfs)' >>"$SMB_TEST_MOUNTS"
expect_failure umount 'work/Case Files'
grep -q 'more than one mount matches this share' "$tmpdir/output"
[[ ! -s $SMB_TEST_LOG ]]
