# themes

a single `theme` key in `home/.chezmoidata/defaults.yml` drives colors across ghostty, pi, claude code, herdr, tmux, nvim, btop, bat, starship, glow, zed, atuin, vicinae, rex and sketchybar. the tracked default is `moonfly`; an existing host-local override still takes precedence.

## switching

```sh
theme                    # fuzzy interactive picker (fzf)
theme tokyonight-night   # switch directly
theme --list             # list available themes (active marked)
theme --current          # print active theme
```

type to fuzzy-filter theme names, then press Enter to select. Escape or Ctrl-C cancels without changing files or applying configuration. the picker requires the already-provisioned [fzf](https://github.com/junegunn/fzf#usage); direct selection does not.

the picker's right-hand pane previews the highlighted theme. It paints a short prompt, a few lines of code, a git diff and a status line in that theme's palette on its background, so you can judge it before switching. The preview reads `themes.<key>.palette` from `themes.yml` with [yq](https://github.com/mikefarah/yq), which `mise` provides on the Mac. Without `yq` the picker runs with no preview, and `theme <key>` never uses it.

the script writes the choice to `home/.chezmoidata/local.yml`, applies configuration with `--exclude=scripts,externals`, then runs only the Pi and Claude Code theme hooks for the current OS. It does not install packages, update plugins or sync private repositories.

tmux, ghostty, herdr, rex, borders, sketchybar, nvim and claude code are live-reloaded where available.

a few apps need a manual restart to pick up the new theme:

- btop, mactop, zed
- `bat` re-reads its config on next invocation

## harness integrations

### pi

on personal machines, dotfiles generate one theme named `chezmoi` at `~/.pi/agent/themes/chezmoi.json`. select it with `/theme` in Pi, or set `"theme": "chezmoi"` in the private harness settings.

the private Pi repository owns settings, packages and extensions. dotfiles do not rewrite those choices or generate a separate footer override. the theme writer runs after the external checkout because chezmoi cannot also manage ordinary files inside an external Git repository.

### claude code

on personal machines, dotfiles generate one custom theme at `~/.claude/themes/chezmoi.json`, selected in the private `~/.claude/settings.json` as `"theme": "custom:chezmoi"`. the template maps the palette onto [Claude Code's theme tokens](https://code.claude.com/docs/en/terminal-config); diff colors stay on the `dark` base because the palette has no tinted diff backgrounds. Claude Code watches its themes folder, so open sessions recolor after `theme <name>`. if `~/.claude/themes/` did not exist when a session started, that session needs one restart.

as with pi, the writer runs after the `.claude` external checkout, and the generated file is gitignored in the private repository.

### herdr

herdr uses a chezmoi-generated config at `~/.config/herdr/config.toml`. The template maps the active semantic palette directly onto herdr's custom theme tokens, with the host terminal theme as the fallback.

### atuin

Atuin selects the generated `chezmoi` theme at `~/.config/atuin/themes/chezmoi.toml`. The template maps the active shared palette to Atuin's semantic colors and inherits any future meanings from Atuin's built-in `autumn` theme.

### vicinae

Personal, non-headless macOS machines generate `~/.local/share/vicinae/themes/chezmoi.toml` from the active palette. The theme ID stays `chezmoi`; its display name includes the palette, for example “Chezmoi · moonfly”. The managed profile selects it for both macOS appearance modes. All current palettes are dark, so switching macOS to light mode does not change the launcher to a different palette.

Vicinae's writable `settings.json` is left untouched. [Local settings override imported profiles](https://docs.vicinae.com/config#config-imports), so an existing local theme choice may need a one-time `vicinae theme set chezmoi` in each affected appearance mode. Once selected, the normal `theme` command updates the generated file; Vicinae [watches theme files and reloads them automatically](https://docs.vicinae.com/theming/cli-tools#theme-directory-structure), with no extra reload hook. After changing settings in the GUI, run `cz-vicinae-update` to copy them into the profile and clear the local copies.

### rex

Personal, non-headless macOS machines generate a Ghostty-format theme file at `~/.config/chezmoi-theme/rex/chezmoi`, approximating the semantic palette onto the 16 ANSI colours. `theme` imports it with `rex do client.theme.import`; Rex updates its custom theme named `chezmoi` in place and selects it for dark mode. The light-mode theme is left alone. Client actions need Remote Control turned on in Rex under Settings > General, otherwise the import warns and the other reloads still run. zsh puts the Rex CLI on `PATH` from the app's `Versions/Current` server bundle.

## obsidian palette bridge

Personal, non-headless macOS machines generate `~/.config/chezmoi-theme/obsidian.css`. The stylesheet is dark-only and renders its tokens from the active chezmoi palette, while Minimal remains the UI framework. It owns Minimal's dark core, semantic, highlight, frame, overlay, surface and granular colour tokens; layout and typography remain local. It also supplies the palette's derived HSL components so existing snippets that use Minimal's `--base-*` or `--accent-*` variables do not silently retain the selected Minimal preset.

The public `theme` workflow refreshes this neutral file during `chezmoi apply`. It then invokes the optional executable `~/.config/chezmoi-theme/obsidian-sync` when present, passing the generated stylesheet path as its only argument. That adapter is deliberately not managed by this repository: it reads one absolute vault path from `~/.config/chezmoi-theme/obsidian-vault` (or `OBSIDIAN_THEME_VAULT_CONFIG`), then atomically updates only `.obsidian/snippets/chezmoi-theme.css`. It never edits `appearance.json`, enables snippets, replaces existing snippets, or touches personal overrides such as `[me] my-custom-css.css`.

Enable `chezmoi-theme` manually once in Obsidian and keep `[me] my-custom-css` after it in the enabled snippet order when it should win selector-based rules. The bridge has no `!important` declarations or element rules, so explicit personal rules - including important custom-property overrides - remain overrides. When Style Settings is active, its generated `body.theme-dark.css-settings-manager` rule is deliberately lower-specificity than the bridge; non-colour Style Settings choices such as layout and typography remain local. See [Minimal's custom color scheme guidance](https://minimal.guide/color-schemes) and [Obsidian's CSS snippet instructions](https://help.obsidian.md/snippets).

Do not use an in-vault symlink ([Obsidian symlink limitations](https://help.obsidian.md/symlinks)). A synced vault should have one deliberate writer for this generated file; separate device themes otherwise create last-writer-wins conflicts. On another device, install a private adapter only if that device is intended to regenerate the shared snippet. Rendering tests validate dynamic palette and derived HSL output plus routing, but not Obsidian's live reload or visual cascade.

## github profile card

On personal machines, `cz-profile-card` renders `whoami.svg` for the GitHub profile repo (`~/code/brendanlees`). The two inputs live apart on purpose:

- colours come from the active chezmoi palette, baked in when chezmoi renders the command
- text (rows, tagline, learning list, site) comes from `card.json` in the profile repo

Never edit `whoami.svg` or the README alt text by hand; the next render overwrites both. When `README.md` sits next to the output, the command rewrites its `whoami.svg` alt text from the same `card.json`, and fails if that image tag is missing.

```sh
# change the card's text
cd ~/code/brendanlees && git switch -c tweak/card
$EDITOR card.json
cz-profile-card                  # rewrites whoami.svg and the README alt text

# preview without touching the repo (README is only synced next to the output)
cz-profile-card /tmp/whoami.svg

# render a theme other than the active one, e.g. to keep the published colours
chezmoi execute-template --override-data '{"theme":"moonfly"}' \
  --file ~/.local/share/chezmoi/home/dot_local/bin/executable_cz-profile-card.tmpl \
  | python3 -
```

Run on its own, `cz-profile-card` only writes files. It refuses a missing directory or `card.json`. For card text changes, review the diff, then commit and push in the profile repo yourself.

## publishing a theme

Plain `theme` and `theme <name>` never touch the publishing repos. Use `theme --publish` to publish the active theme, or `theme <name> --publish` to switch and publish in one run (`--publish` can also come first). To use the picker, run `theme` first, then `theme --publish`.

Publishing updates the GitHub profile card in `~/code/brendanlees` and the not-github portfolio in `~/code/homelab/forgejo-bridge`. Set `THEME_PROFILE_REPO` or `THEME_PORTFOLIO_REPO` to use a different checkout. Both must be on `main` at exactly the same commit as `origin/main` after fetching, and clean except for `whoami.svg` in the profile repo and the generated theme CSS, JSON and favicon in the portfolio repo. A terminal, `cz-profile-card` and `bun` are required.

After rendering, `theme` shows both diff stats and asks once before committing. Declining leaves the rendered files uncommitted. Confirming commits only the generated files (including the profile README's alt text), as `theme: <name>`, and pushes each changed repo to `origin/main`. Publishing refuses checkouts with unpushed commits. Pushing the portfolio updates the site. If a step fails, publishing stops; an earlier commit or push is not undone.

## file overview

| file                                                                          | role                                                                                    |
| ----------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `home/.chezmoidata/defaults.yml`                                              | tracked default - falls back here if no override                                        |
| `home/.chezmoidata/local.yml`                                                 | gitignored, host-local override - `theme` writes here                                   |
| `home/.chezmoidata/themes.yml`                                                | registry: palette + per-app theme names                                                 |
| `home/.chezmoitemplates/pi-theme.json.tmpl`                                   | shared source for the generated pi theme                                                |
| `home/.chezmoitemplates/claude-theme.json.tmpl`                               | shared source for the generated claude code theme                                       |
| `home/dot_config/atuin/themes/chezmoi.toml.tmpl`                              | generated Atuin theme using the active shared palette                                   |
| `home/dot_config/chezmoi-theme/rex/chezmoi.tmpl`                              | Ghostty-format 16-colour approximation of the active palette, imported into Rex         |
| `home/dot_config/herdr/config.toml.tmpl`                                      | tmux-compatible herdr keys and generated custom palette                                 |
| `home/.chezmoiscripts/run_onchange_after_configure-pi-theme.py.tmpl`          | posix atomic writer for `~/.pi/agent/themes/chezmoi.json` after the `.pi` external sync |
| `home/.chezmoiscripts/windows/run_onchange_after_configure-pi-theme.ps1.tmpl` | windows atomic writer for the same generated runtime theme                              |
| `~/.pi/agent/themes/chezmoi.json`                                             | pi generated runtime output (gitignored)                                                |
| `home/.chezmoiscripts/run_onchange_after_configure-claude-theme.py.tmpl`      | posix atomic writer for `~/.claude/themes/chezmoi.json` after the `.claude` external sync |
| `home/.chezmoiscripts/windows/run_onchange_after_configure-claude-theme.ps1.tmpl` | windows atomic writer for the same claude code theme                                |

chezmoi merges `home/.chezmoidata/*.yml` 'lexicographically', so `local.yml` beats `defaults.yml`.

## github palette provenance and app fallbacks

the GitHub imports cover the upstream dark styles except Colorblind and Tritanopia; light styles are excluded. Palette values come from [github-nvim-theme at `c106c9472154d6b2c74b74565616b877ae8ed31d`](https://github.com/projekt0n/github-nvim-theme/tree/c106c9472154d6b2c74b74565616b877ae8ed31d), the upstream `main` revision checked for this import (newer than release `v1.1.2`, commit `8db454eb272eabb349209ec62ceb63b8eea5f011`). This is palette provenance, not a plugin version change.

values were evaluated from the upstream [palette modules and Primer primitives](https://github.com/projekt0n/github-nvim-theme/tree/c106c9472154d6b2c74b74565616b877ae8ed31d/lua/github-theme/palette), using the [spec API](https://github.com/projekt0n/github-nvim-theme/blob/c106c9472154d6b2c74b74565616b877ae8ed31d/lua/github-theme/spec.lua): `bg`, `surface`, `surface_alt` use spec `bg1`, `bg2`, `bg3`; foreground/muted use `fg1`/`fg2`; comments use `syntax.comment`. Border/accent use palette `border.default`/`accent.fg`; primary/alternate/secondary use `blue.base`/`blue.bright`/`magenta.base`; success uses `success.fg`, warning/error/info use diagnostics, and info-alt/orange use `cyan.base`/`orange`. Tool backgrounds use upstream `neutral.subtle`/`danger.subtle`, including its own blend rounding. These are semantic mappings, not a complete copy of Neovim syntax highlighting or an app-wide accessibility guarantee.

- Neovim selects each exact upstream colorscheme through the existing plugin. `nvim-dark` remains unchanged: its palette is Nvim Dark, with only its Neovim mapping pointing to `github_dark`.
- Ghostty uses the corresponding bundled [GitHub terminal ports](https://github.com/mbadolato/iTerm2-Color-Schemes/tree/752a9c079396cc9939b86e893578ed81e80c140f/ghostty), not semantic recolouring. These are family matches, not exact Neovim palettes: notably “GitHub Dark” has background `#101216` and foreground `#8b949e`, versus Neovim's `#30363d`/`#e6edf3`. Default, Dimmed and High Contrast match the main background/foreground but differ in terminal accents, selections and ANSI colors.
- bat and btop retain the shipped `tokyonight_night` fallback; tmux-ukiyo uses `tokyonight/night` with the existing semantic overrides; Zed uses the existing “Tokyo Night” fallback, not a GitHub palette. No new app assets or plugins are installed.
- Starship palettes are generated from the registry. Glow's `auto` mapping selects the generated `chezmoi.json` style, not a built-in GitHub theme. Other semantic consumers, including Pi, use the imported colors through their existing templates.

## adding a theme

edit `home/.chezmoidata/themes.yml` and add a new entry under `themes:` with both blocks fully populated:

```yaml
themes:
  my-theme:
    palette:
      bg: "#..."
      # ...every key listed in existing themes
    apps:
      ghostty: "Theme Name"
      btop: "theme_name"
      # ...every app listed in existing themes
```

then `theme my-theme` to switch.
