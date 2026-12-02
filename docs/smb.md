# smb

`smb` mounts shares on demand through macOS, like Finder's Connect to Server. It does not mount at login or run in the background. When macOS prompts for credentials, choose to remember the password in Keychain. Never put a password in the URL.

## setup

Create a Bitwarden secure note named `smb-shares` and paste the JSON below into its Notes field. Use a unique `name` per entry, even if two hosts export a share with the same name. `group` is a label for searching the picker. URLs are `smb://[user@]host/share`, using a hostname or IPv4 address and a share root on the default SMB port. Percent-encode spaces and other special characters in the share, for example `Example%20Files`. Omit the user to let macOS prompt for it.

```json
{
  "open_with": "finder",
  "shares": [
    {"name": "work/files", "group": "Work files", "url": "smb://example@files.example.invalid/Example%20Files"},
    {"name": "archive/files", "group": "Archive", "url": "smb://archive.example.invalid/Example%20Files"}
  ]
}
```

Unlock the vault, run `rbw sync` (or `bw sync` with an unlocked `BW_SESSION` if rbw is not installed), then run `smb sync`. Repeat after editing the note. `smb sync` prefers `rbw` when installed and leaves the local file untouched if the vault or validation fails. Set `SMB_BW_ITEM` to use a different note name or ID. The local file is `${XDG_CONFIG_HOME:-$HOME/.config}/smb/shares.json` unless `SMB_CONFIG` specifies a different file. Keep it private: it contains your share addresses and may include usernames.

## usage

Run `smb` to fuzzy-pick a share. Enter toggles the mount and uses `open_with` (`finder`, `yazi`, or `none`) after a new mount. Ctrl-O opens in Finder, Ctrl-Y opens yazi in the current terminal, and Ctrl-U unmounts. Either open shortcut mounts first if needed.

- `smb ls` prints tab-separated name, group, mount state, and (when mounted) the local path. `smb names` prints one name per line.
- `smb mount NAME` mounts if needed and prints the local path without opening it.
- `smb open [--finder|--yazi] NAME` mounts if needed and uses `open_with` unless overridden. `none` mounts without opening anything.
- `smb umount [-f] NAME` unmounts if mounted. Use `-f` only if a normal unmount fails and you are sure no writes are in progress.

A successful action exits 0, including mounting an already mounted share or unmounting an absent one. Errors exit nonzero; an interrupted picker returns 130. The picker needs `fzf`, all share commands need `jq`, and opening in yazi requires `yazi`.

## smb signing

Leave the default on current macOS. [Apple's packet-signing guide](https://support.apple.com/en-us/101442) says the `signing_required=no` tweak is for macOS 10.13.3 and earlier. Since 10.13.4, the client does not require signing by default but can still negotiate it with the server. The current `man 5 nsmb.conf` also lists `no` as the default. Setting it explicitly is not a speed tweak on a modern Mac, does not force an unsigned connection, and cannot override a server that requires signing. Signing protects against tampering; don't weaken the server's policy for performance.

To inspect a live session, look for `SIGNING_ON` in the share's output:

```sh
smbutil statshares -a
```

If you previously added a signing override to `/etc/nsmb.conf`, back up the file and remove only the line you added. Skip this if the file or override does not exist.

```sh
backup="/etc/nsmb.conf.before-signing-$(date +%Y%m%d-%H%M%S)"
sudo cp -p /etc/nsmb.conf "$backup" && sudoedit /etc/nsmb.conf
sudo diff -u "$backup" /etc/nsmb.conf
```

Unmount and reconnect before checking again with `smbutil statshares -a`. To undo the edit in the same shell (if no unrelated changes were made since the backup):

```sh
sudo cp -p "$backup" /etc/nsmb.conf
```
