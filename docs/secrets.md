# secrets

## GitHub authentication

Keep dependency downloads separate from repository work. A low-privilege download token can authenticate successfully without having permission to create a PR.

### Download token provisioning

Use a low-privilege GitHub token for public release downloads. A fine-grained token with no repository permissions is sufficient to raise the API rate limit.

Interactive non-minimal initialization prompts for a token with hidden input if none is supplied by the environment, Bitwarden or the existing cache. The response is saved in the private chezmoi config for subsequent installs. A blank response or a missing token in non-interactive initialization stops init before apply starts. The token is not checked against GitHub during init; it must be valid and unexpired.

The `minimal` role skips this prompt and requirement because it does not install mise tools.

For automation, provide it **before the first init** through the dedicated input:

```sh
GITHUB_DOWNLOAD_TOKEN=your-download-token chezmoi init --apply brendanlees
```

On personal machines, init prefers a configured `rbw` on PATH. Run `rbw unlock` before init. If `rbw` is absent, unlock the official CLI with `export BW_SESSION=$(command bw unlock --raw)`. In zsh, `cz-bw-init --apply brendanlees` handles either unlock. SSH attachment provisioning still uses the official CLI (see [SSH refresh behavior](ssh.md#refresh-behavior)).

Init uses `GITHUB_DOWNLOAD_TOKEN`, then Bitwarden's `read_only_token` when available, then the existing private `github_token` cache. It never takes a download credential from `GH_TOKEN`, `GITHUB_TOKEN`, or `GITHUB_PERSONAL_ACCESS_TOKEN`. Existing caches remain compatible; if one previously captured a repository token, explicitly replace it through the dedicated input or Bitwarden.

Installing Bitwarden in an apply hook is too late for that init's secret lookup. Ansible-managed non-minimal hosts must inject their vault-encrypted download token as `GITHUB_DOWNLOAD_TOKEN` during initialization, with `no_log: true` on the credential-bearing task. Ordinary apply uses the cached token. Never commit the generated chezmoi config or paste its contents into logs.

### First apply and subsequent downloads

The tool-install hook makes the cache available within its own process before its first `mise install`, unless `GITHUB_TOKEN` is already supplied. It runs before the other after-hooks, from the home directory, without needing an interactive shell. A failed install stops apply rather than recording success. Mise also resolves the cache on demand through `github.credential_command`; its explicit environment overrides still follow mise's own precedence.

Zsh and PowerShell do **not** automatically export a token or copy a saved `gh` login into the environment. Their `gh-download-token` function reads only the private download cache when explicitly called. It replaces the old ambiguous `gh-token` helper; `GH_TOKEN_AUTOEXPORT` is no longer used. For a POSIX command that needs a download token:

```sh
GITHUB_TOKEN="$(gh-download-token)" your-download-command
```

This scopes the export to that command. The accessor outputs a secret, so do not run it directly in shared logs. `GITHUB_DOWNLOAD_TOKEN` is an init input, not a general-purpose environment variable understood by third-party tools.

Check mise's active source with `mise token github`. The token is masked by default. This checks token selection, not whether GitHub accepts it.

### PRs and repository work

Use `gh auth login --hostname github.com` once per machine/account and let GitHub CLI manage the login in the system credential store. If no credential store is available, `gh` can fall back to a plaintext file; check `gh auth status --hostname github.com` for the storage location. Dotfiles do not provision or overwrite this login.

For headless agents, inject a separate repository credential as `GH_TOKEN` into that agent's environment. Give it access to the intended repositories and the permissions required for its operations, including PR creation. Do not broaden the download token to solve PR failures.

GitHub CLI selects **`GH_TOKEN`, then `GITHUB_TOKEN`, then its stored login**. Explicit project/CI overrides remain respected. A valid login or a successful read request does not prove PR write permission. Git-over-SSH authentication is also separate from API authentication.

### Migrating existing sessions

After applying the updated profiles, clear the old automatic export in your current POSIX shell, then check the stored login without environment overrides:

```sh
unset GITHUB_TOKEN
env -u GH_TOKEN -u GITHUB_TOKEN gh auth status --hostname github.com
```

If no stored login exists, sign in without those overrides:

```sh
env -u GH_TOKEN -u GITHUB_TOKEN gh auth login --hostname github.com
```

On PowerShell, clear the old process export with `$env:GITHUB_TOKEN = $null`. If an older apply also saved it persistently, remove that legacy User variable:

```powershell
[Environment]::SetEnvironmentVariable('GITHUB_TOKEN', $null, 'User')
```

Temporarily clear any intentional `GH_TOKEN` override as well when diagnosing or setting up the stored login. Do not remove credentials from CI jobs that require them.

Restart terminals and agents from a clean parent environment. Existing processes retain inherited variables; a new shell launched inside an old terminal, tmux server, or agent can still inherit the stale export. Profiles deliberately do not unset user-supplied tokens. Remove old exports from project or launcher configuration if the problem returns there.

## bitwarden cache refresh

Normal `chezmoi update` and `chezmoi apply` use cached init data. SSH provisioning uses Bitwarden only until its first successful setup; later refreshes are explicit (see [SSH refresh behavior](ssh.md#refresh-behavior)). Reinitialization, including `chezmoi update --init`, can still query Bitwarden.

After changing Bitwarden-backed init data, re-run `chezmoi init --apply brendanlees`; `chezmoi apply` alone does not refresh cached init data. Unset `GITHUB_DOWNLOAD_TOKEN` first if Bitwarden should supply its replacement. Ambient `GITHUB_TOKEN` and `GH_TOKEN` no longer affect what init caches.

## adding Bitwarden-backed init data

With the vault unlocked, `cz-bw-fields <search> [field...]` prints a lookup block to paste into `home/.chezmoi.toml.tmpl` for each matching item. It prints all custom fields when none are named. Field names that are not template identifiers, such as `api-key`, are read through `index` and get an underscored key. The helper prints only item ids and field names, never values.

```sh
cz-bw-fields ha-mcp secret_path
```

## pi web access and context7 keys

The Exa key (`bw_exa.api_key`) and the Context7 key (`bw_context7.api_key`) are cached at init like the other items. They are written only where `~/.pi/agent` exists, so the pi-config checkout is present.

- `~/.config/pi/web-search.json` renders from `dot_config/pi/private_web-search.json.tmpl`, gated in `.chezmoiignore`. The Exa key is omitted when absent.
- The Traefik IPv4 address is local, not committed. It is read from `pi_web.traefik_address` in the chezmoi config, or prompted once on an interactive personal init. A valid address enables SearXNG (`search.lab.brendans.cloud`), Firecrawl (`firecrawl.lan.brendans.cloud`), the `http` then `firecrawl` fetch chain, `firecrawlFreshScrape: true` (the Firecrawl server fetches targets itself, so its egress firewall, homelab PR #140, must stay in place), and one `/32` entry in `ssrf.allowRanges`. Any other value omits all four, so no half-configured file is written. This `/32` is global, so `fetch_content` can reach any host that resolves to that Traefik address. Exa stays out of fetch routing, and hosted fetchers stay off.
- `~/.pi/agent/extensions/context7/config.json` is written by `run_onchange_after_configure-context7.py.tmpl` with mode 0600. The `.pi` path belongs to the pi-config external, so chezmoi cannot manage a source file there. The script skips the write when the key is absent, which leaves a hand-set config alone.

After a key changes, run `chezmoi init --apply brendanlees` to refresh the cache. A plain `chezmoi apply` cannot see the new value.
