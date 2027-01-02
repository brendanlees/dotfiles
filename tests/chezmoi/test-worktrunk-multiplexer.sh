#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
config="$repo_root/home/dot_config/worktrunk/config.toml"

python3 - "$config" <<'PY'
import json
import os
import shlex
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

config = tomllib.loads(Path(sys.argv[1]).read_text())
commands = {
    hook: next(iter(config[hook].values()))
    for hook in ("post-switch", "post-start")
}
branch = "feature-multiplexer"
worktree = "/tmp/worktree with 'quotes'"
commands = {
    hook: command.replace("{{ branch | sanitize }}", shlex.quote(branch)).replace(
        "{{ worktree_path }}", shlex.quote(worktree)
    )
    for hook, command in commands.items()
}

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    log = root / "calls.jsonl"
    stub = root / "tmux"
    stub.write_text(f"#!{sys.executable}\n" + '''
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
with open(os.environ["CALL_LOG"], "a") as log:
    log.write(json.dumps([Path(sys.argv[0]).name, *args]) + "\\n")
if args[:1] == ["display-message"]:
    if os.environ.get("FAIL_QUERY"):
        sys.exit(1)
    print(os.environ["PANE_COUNT"])
''')
    stub.chmod(0o755)

    def run(hook, context, count=1, fail=False):
        env = os.environ.copy()
        for key in ("TMUX", "TMUX_PANE"):
            env.pop(key, None)
        env.update(context, PATH=f"{root}:{env['PATH']}", CALL_LOG=str(log),
                   PANE_COUNT=str(count), FAIL_QUERY="1" if fail else "")
        log.write_text("")
        result = subprocess.run(["sh", "-c", commands[hook]], env=env,
                                capture_output=True, text=True)
        assert (result.returncode != 0) == fail, result.stderr
        return [json.loads(line) for line in log.read_text().splitlines()]

    tmux = {"TMUX": "/tmp/tmux,1,0", "TMUX_PANE": "%7"}
    for context in ({}, {"TMUX_PANE": "%7"}, {"TMUX": "/tmp/tmux,1,0"}):
        for hook in commands:
            assert run(hook, context) == []

    rename = ["tmux", "rename-window", "-t", "%7", branch]
    query = ["tmux", "display-message", "-p", "-t", "%7", "#{window_panes}"]
    split = ["tmux", "split-window", "-h", "-d", "-t", "%7", "-c", worktree]
    assert run("post-switch", tmux) == [rename]
    for count in (1, 2, 3):
        assert run("post-start", tmux, count) == [query] + ([split] if count == 1 else [])
    assert run("post-start", tmux, fail=True) == [query]
PY

echo "Worktrunk tmux routing and pane setup ok"
