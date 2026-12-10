#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
source_root="$repo_root/home"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

exa_sentinel='exa-fixture-key'
context7_sentinel='context7-fixture-key'
# Documentation-range fixture; the real Traefik address stays in local chezmoi data.
traefik_fixture='192.0.2.10'

minimal_source="$tmpdir/source"
mkdir -p "$minimal_source/dot_config/pi" "$minimal_source/.chezmoiscripts"
cp "$source_root/dot_config/pi/private_web-search.json.tmpl" "$minimal_source/dot_config/pi/"
cp "$source_root/.chezmoiscripts/run_onchange_after_configure-context7.py.tmpl" \
  "$minimal_source/.chezmoiscripts/"
cp "$source_root/.chezmoiignore" "$minimal_source/"

mode_of() {
  if stat -f '%Lp' "$1" >/dev/null 2>&1; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

role_data() {
  printf '%s\n' '  personal = true' '  work = false' '  homelab = false' \
    '  headless = false' '  ephemeral = false' '  minimal = false'
}

# Fixture TOML is assembled from variables, not literal values.
keyed_config=$(
  printf '[data]\n'
  role_data
  printf '\n[data.bw_exa]\n  api_key = "%s"\n' "$exa_sentinel"
  printf '\n[data.bw_context7]\n  api_key = "%s"\n' "$context7_sentinel"
  printf '\n[data.pi_web]\n  traefik_address = "%s"\n' "$traefik_fixture"
)
unset_config=$(
  printf '[data]\n'
  role_data
  printf '\n[data.bw_exa]\n  api_key = "%s"\n' "$exa_sentinel"
  printf '\n[data.bw_context7]\n  api_key = "%s"\n' "$context7_sentinel"
  printf '\n[data.pi_web]\n  traefik_address = ""\n'
)
invalid_config=$(
  printf '[data]\n'
  role_data
  printf '\n[data.bw_exa]\n  api_key = "%s"\n' "$exa_sentinel"
  printf '\n[data.bw_context7]\n  api_key = "%s"\n' "$context7_sentinel"
  printf '\n[data.pi_web]\n  traefik_address = "10.0.0.0/8"\n'
)
absent_config=$(
  printf '[data]\n'
  role_data
  printf '\n[data.bw_exa]\n\n[data.bw_context7]\n'
)

# Renders into $tmpdir/home-$name. HOME is the case home so the ignore file's
# stat check sees that machine's ~/.pi/agent, not the real one.
render() {
  local name=$1 config=$2 checkout=$3
  local home="$tmpdir/home-$name"
  local config_file="$tmpdir/chezmoi-$name.toml"

  mkdir -p "$home"
  if [[ $checkout == yes ]]; then
    mkdir -p "$home/.pi/agent"
  fi
  printf '%s\n' "$config" >"$config_file"
  if ! HOME="$home" chezmoi apply \
    --source "$minimal_source" \
    --config "$config_file" \
    --destination "$home" \
    --force \
    --no-tty >"$tmpdir/$name.out" 2>&1; then
    echo "$name apply failed" >&2
    cat "$tmpdir/$name.out" >&2
    exit 1
  fi
}

# Address and keys present: the self-hosted endpoints, the fetch chain and one
# /32 range render; Exa stays out of fetch routing; hosted fetchers stay off.
render keyed "$keyed_config" yes
keyed_home="$tmpdir/home-keyed"
EXA="$exa_sentinel" CTX="$context7_sentinel" ADDR="$traefik_fixture" python3 - "$keyed_home" <<'PY'
import json
import os
import sys
from pathlib import Path

home = Path(sys.argv[1])
search = json.loads((home / ".config/pi/web-search.json").read_text())
context7 = json.loads((home / ".pi/agent/extensions/context7/config.json").read_text())
assert search.get("exaApiKey") == os.environ["EXA"], "web-search.json missing the Exa key"
assert context7 == {"apiKey": os.environ["CTX"]}, "context7 config has unexpected shape"
assert search["searxngBaseUrl"] == "https://search.lab.brendans.cloud"
assert search["firecrawlBaseUrl"] == "https://firecrawl.lan.brendans.cloud"
assert search["firecrawlFreshScrape"] is True, "fresh scrape must be on with the Firecrawl endpoint"
assert search["fetchRouting"]["providers"] == ["http", "firecrawl"], "fetch chain must be http then firecrawl"
assert search["ssrf"]["allowRanges"] == [f"{os.environ['ADDR']}/32"], "SSRF range must be the single /32"
assert "allowRemoteHostedProviders" not in json.dumps(search), "hosted fetchers must stay off"
assert "exa" not in search["fetchRouting"]["providers"], "Exa must stay out of fetch routing"
PY
[[ $(mode_of "$keyed_home/.config/pi/web-search.json") == 600 ]] || {
  echo "web-search.json expected mode 0600" >&2
  exit 1
}
[[ $(mode_of "$keyed_home/.pi/agent/extensions/context7/config.json") == 600 ]] || {
  echo "context7 config.json expected mode 0600" >&2
  exit 1
}

# Address unset or invalid: the self-hosted keys are omitted entirely rather
# than rendering a half-configured file, and the Exa key still renders.
for case_name in unset invalid; do
  if [[ $case_name == unset ]]; then
    case_config=$unset_config
  else
    case_config=$invalid_config
  fi
  render "$case_name" "$case_config" yes
  CASE="$case_name" python3 - "$tmpdir/home-$case_name" <<'PY'
import json
import os
import sys
from pathlib import Path

home = Path(sys.argv[1])
search = json.loads((home / ".config/pi/web-search.json").read_text())
for omitted in ("searxngBaseUrl", "firecrawlBaseUrl", "fetchRouting", "ssrf"):
    assert omitted not in search, f"{os.environ['CASE']}: {omitted} must be omitted"
assert search.get("exaApiKey"), f"{os.environ['CASE']}: Exa key must still render"
PY
done

# Keys absent on a Pi checkout machine: the Exa key is omitted, and a
# hand-set Context7 config already on the machine is left untouched.
preserve_dir="$tmpdir/home-absent/.pi/agent/extensions/context7"
mkdir -p "$preserve_dir"
printf '{"apiKey": "%s"}\n' "$context7_sentinel" >"$preserve_dir/config.json"
cp "$preserve_dir/config.json" "$tmpdir/before.json"
render absent "$absent_config" yes
python3 - "$tmpdir/home-absent" <<'PY'
import json
import sys
from pathlib import Path

home = Path(sys.argv[1])
search = json.loads((home / ".config/pi/web-search.json").read_text())
assert "exaApiKey" not in search, "absent Exa secret must omit the key"
PY
cmp "$tmpdir/before.json" "$preserve_dir/config.json" || {
  echo "absent Context7 key must not overwrite a hand-set config" >&2
  exit 1
}

# No Pi checkout: neither target is managed, even with keys present.
render no-checkout "$keyed_config" no
if [[ -e "$tmpdir/home-no-checkout/.config/pi/web-search.json" ||
  -e "$tmpdir/home-no-checkout/.pi/agent/extensions/context7/config.json" ]]; then
  echo "Pi configs must not render without ~/.pi/agent" >&2
  exit 1
fi

echo "pi private config ok"
