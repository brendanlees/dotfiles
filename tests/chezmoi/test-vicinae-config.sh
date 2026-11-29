#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python3 - "$repo_root" <<'PY'
import importlib.util
import io
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import zipfile

sys.dont_write_bytecode = True
root = Path(sys.argv[1])
config = root / "home/dot_config/vicinae"
def without_vault(temp):
    fake_bin = temp / "bin"
    fake_bin.mkdir()
    bw = fake_bin / "bw"
    bw.write_text("#!/bin/sh\necho 'Bitwarden must not run during render/apply' >&2\nexit 99\n")
    bw.chmod(0o700)
    return {**os.environ, "PATH": str(fake_bin) + os.pathsep + os.environ["PATH"]}

def render(template, home, data=None, *, parse=json.loads):
    with tempfile.TemporaryDirectory() as temporary:
        temp = Path(temporary)
        (temp / "config.toml").write_text("[data]\n")
        result = subprocess.run([
            "chezmoi", "execute-template", "--source", str(root),
            "--config", str(temp / "config.toml"),
            "--persistent-state", str(temp / "state.boltdb"),
            "--override-data", json.dumps({"chezmoi": {"homeDir": home}, **(data or {})}),
        ], input=template.read_text() if isinstance(template, Path) else template,
           check=True, capture_output=True, text=True, env=without_vault(temp))
        return parse(result.stdout)

profile = render(config / "profile.json.tmpl", "/Users/alice")
definitions = render(root / "home/.chezmoitemplates/vicinae-shortcuts.json.tmpl", "/Users/alice")
# Exercise launcher scripts directly, independently of their chosen hotkeys.
notes_command = 'bash "$HOME/.local/share/vicinae/scripts/obsidian-daily.sh"'
terminal_command = 'bash "$HOME/.config/aerospace/focus-terminal.sh"'
providers = profile.get("providers", {})

# Alt+N and Alt+T must not interfere with each other's Rex windows.
# Keep these launcher regressions with the binding's existing contract owner.
fake_tool = r'''#!/usr/bin/env python3
import fcntl, json, os, sys, time
from pathlib import Path

tool, args = Path(sys.argv[0]).name, sys.argv[1:]
if tool == "lockf":
    assert args == ["-s", "-t", "0", "9"]
    try:
        fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit(75)
    sys.exit(0)
if tool == "rex":
    # rex may autostart a server, which must not inherit the launch lock.
    try:
        os.fstat(9)
    except OSError:
        pass
    else:
        raise AssertionError("rex inherited launch lock")

NEW = 43
with open(os.environ["FAKE_STATE"] + ".lock", "w") as guard:
    fcntl.flock(guard, fcntl.LOCK_EX)
    state_file = Path(os.environ["FAKE_STATE"])
    state = json.loads(state_file.read_text())
    with open(os.environ["FAKE_LOG"], "a") as log:
        log.write(json.dumps([tool, *args]) + "\n")
    def session(session_id):
        return next(s for s in state["sessions"] if s["session_id"] == session_id)
    if tool == "sleep":
        pass
    elif tool == "open":
        assert args == ["-a", "Rex"]
        state["app"] = True
    elif tool == "aerospace":
        if args[:1] == ["list-windows"]:
            assert args == ["list-windows", "--all", "--format",
                            "%{window-id} %{app-bundle-id} %{window-title}", "--json"]
            if state.get("aerospace_failed"):
                sys.exit("AeroSpace unavailable")
            if state.get("pending_window") and not state.get("window_missing"):
                if state.get("window_delay", 0):
                    state["window_delay"] -= 1
                else:
                    state["windows"].append(state.pop("pending_window"))
            print(json.dumps(state["windows"]))
        elif args[:1] == ["move-node-to-workspace"]:
            assert args[1:2] == ["--window-id"] and args[3:] == ["8-notes"]
            state["moved"] = int(args[2])
        elif args[:1] == ["focus"]:
            assert args[1:2] == ["--window-id"]
            if state.get("focus_failed"):
                sys.exit("Window unavailable")
            state["focused"] = int(args[2])
        else:
            raise AssertionError(args)
    elif args[:2] == ["ls", "--json"]:
        print(json.dumps({"sessions": [{k: s[k] for k in ("session_id", "label")} for s in state["sessions"]]}))
    elif args[:3] == ["client", "ls", "--json"]:
        print(json.dumps({"clients": [{}, *([{"info": {"kind": "app"}}] if state["app"] else [])]}))
    elif args[:1] == ["new"]:
        assert args == ["new", "notes", "-c", str(Path.home() / "Notes/Obsidian/PKM"), "--window", "notes", "--json"]
        assert Path.cwd() == (Path.home() / "Notes/Obsidian/PKM").resolve()
        state["sessions"].append({"session_id": "session:notes", "label": "notes", "foreground": "login"})
        print(json.dumps({"session_id": "session:notes"}))
    elif args[:2] == ["session", "inspect"]:
        assert args[3:] == ["--json"]
        session(args[2])
        print(json.dumps({"active_window_id": "window:b", "windows": [
            {"window_id": "window:a", "focused_block_id": "block:a"},
            {"window_id": "window:b", "focused_block_id": "block:notes"},
        ]}))
    elif args[:2] == ["block", "call"]:
        assert args[2:] == ["-s", "session:notes", "-b", "block:notes", "process"]
        notes = session("session:notes")
        if notes["foreground"] == "login" and state.get("shell_delay", 0):
            state["shell_delay"] -= 1
        elif notes["foreground"] == "login":
            notes["foreground"] = "-zsh"
        print(json.dumps({"foreground": {"argv0": notes["foreground"]}} if notes["foreground"] else {}))
    elif args[:1] == ["send"]:
        assert args[1:5] == ["-s", "session:notes", "-b", "block:notes"]
        session("session:notes")["foreground"] = "nvim"
    elif args[:1] == ["send-key"]:
        assert args[1:] == ["-s", "session:notes", "-b", "block:notes", "enter"]
    elif args == ["do", "client.window.new"]:
        if not state["app"]:
            sys.exit("no Rex app is connected")
        # Rex opens each new window on a fresh session.
        for label in state.get("new_sessions", ["shy-savanna"]):
            state["sessions"].append({"session_id": "session:" + label, "label": label, "foreground": "-zsh"})
        state["pending_window"] = {
            "window-id": NEW, "app-bundle-id": "com.superlogical.rex", "window-title": "zsh ~ - shy-savanna",
        }
    elif args[:2] == ["do", "session.select"]:
        # Rex shows the session in whichever window is focused.
        assert state.get("focused") == NEW, "selected a session in the wrong window"
        label = session(args[2].removeprefix("session_id="))["label"]
        next(w for w in state["windows"] if w["window-id"] == NEW)["window-title"] = "notes - " + label
    elif args[:1] == ["kill"]:
        state["killed"] = state.get("killed", []) + args[1:]
        state["sessions"] = [s for s in state["sessions"] if s["session_id"] not in args[1:]]
    else:
        raise AssertionError((tool, args))
    state_file.write_text(json.dumps(state))
if tool == "sleep":
    time.sleep(0.01)
'''

notes_session = {"session_id": "session:notes", "label": "notes", "foreground": "-zsh"}
work_session = {"session_id": "session:work", "label": "work", "foreground": "-zsh"}
notes_window = {"window-id": 42, "app-bundle-id": "com.superlogical.rex", "window-title": "notes - notes"}
unrelated_windows = [
    {"window-id": 11, "app-bundle-id": "com.superlogical.rex", "window-title": "nvim - notes-api"},
    {"window-id": 12, "app-bundle-id": "com.superlogical.rex", "window-title": "zsh ~ - work"},
    {"window-id": 13, "app-bundle-id": "unrelated.app", "window-title": "notes - notes"},
]
daily = "cd ~/Notes/Obsidian/PKM && nvim -c 'Obsidian today'"
start_nvim = [
    ["rex", "send", "-s", "session:notes", "-b", "block:notes", daily],
    ["rex", "send-key", "-s", "session:notes", "-b", "block:notes", "enter"],
]
def focus_notes(window_id=43):
    return [
        ["aerospace", "move-node-to-workspace", "--window-id", str(window_id), "8-notes"],
        ["aerospace", "focus", "--window-id", str(window_id)],
    ]
open_window = [
    ["rex", "do", "client.window.new"],
    ["aerospace", "focus", "--window-id", "43"],
    ["rex", "do", "session.select", "session_id=session:notes"],
    ["rex", "kill", "session:shy-savanna"],
    *focus_notes(),
]

from contextlib import contextmanager
@contextmanager
def rex_launcher(command=notes_command, **state):
    with tempfile.TemporaryDirectory(prefix="rex launcher ") as temporary:
        temp = Path(temporary)
        (temp / "Notes/Obsidian/PKM").mkdir(parents=True)
        script = temp / ".local/share/vicinae/scripts/obsidian-daily.sh"
        script.parent.mkdir(parents=True)
        shutil.copy(root / "home/dot_local/share/vicinae/scripts/executable_obsidian-daily.sh", script)
        terminal_script = temp / ".config/aerospace/focus-terminal.sh"
        terminal_script.parent.mkdir(parents=True)
        shutil.copy(root / "home/dot_config/aerospace/executable_focus-terminal.sh", terminal_script)
        initial_windows = state.get("windows", unrelated_windows)
        for tool in ["rex", "aerospace", "open", "sleep", "lockf"]:
            (temp / tool).write_text(fake_tool)
            (temp / tool).chmod(0o700)
        state_file, log_file = temp / "state.json", temp / "calls.log"
        state_file.write_text(json.dumps({
            "app": True, "windows": unrelated_windows, "sessions": [work_session, notes_session], **state,
        }))
        def invoke(*, fail=None):
            log_file.write_text("")
            result = subprocess.run(
                ["/bin/bash", "-c", command],
                capture_output=True, text=True, timeout=15,
                env={**os.environ, "HOME": str(temp),
                     "PATH": str(temp) + os.pathsep + os.environ["PATH"],
                     "FAKE_STATE": str(state_file), "FAKE_LOG": str(log_file)},
            )
            if fail:
                assert result.returncode != 0 and fail in result.stderr, result
            else:
                assert result.returncode == 0, result.stderr
            reads = (["ls"], ["client", "ls"], ["session", "inspect"], ["block", "call"])
            calls = [json.loads(line) for line in log_file.read_text().splitlines()]
            calls = [call for call in calls if not (
                (call[0] == "rex" and any(call[1:1 + len(r)] == list(r) for r in reads))
                or call[:2] == ["aerospace", "list-windows"] or call[0] == "sleep"
            )]
            current = json.loads(state_file.read_text())
            assert current["windows"][:len(initial_windows)] == initial_windows, "existing windows stay untouched"
            return calls, current
        yield invoke, state_file, temp

# Cold start waits for the new session's shell before starting Neovim once.
with rex_launcher(sessions=[work_session], shell_delay=2, window_delay=2) as (invoke, state_file, temp):
    calls, state = invoke()
    assert calls == [
        ["rex", "new", "notes", "-c", str(temp / "Notes/Obsidian/PKM"), "--window", "notes", "--json"],
        *start_nvim, *open_window,
    ]
    assert [s["label"] for s in state["sessions"]] == ["work", "notes"], "only the throwaway session is killed"
    assert state["moved"] == state["focused"] == 43
    calls, state = invoke()
    assert calls == focus_notes(), "repeat Alt+N only focuses the existing notes window"
    # Closing the window keeps the session, so reopening must not retype into Neovim.
    state["windows"] = unrelated_windows
    state_file.write_text(json.dumps(state))
    calls, _ = invoke()
    assert calls == open_window, "reopening shows the running editor without restarting it"

with rex_launcher(windows=[notes_window, *unrelated_windows]) as (invoke, _, _):
    calls, _ = invoke()
    assert calls == focus_notes(42)

with rex_launcher() as (invoke, _, _):
    calls, _ = invoke()
    assert calls == [*start_nvim, *open_window], "an idle notes shell restarts Neovim"

with rex_launcher(sessions=[work_session, notes_session | {"foreground": None}]) as (invoke, _, _):
    calls, _ = invoke()
    assert calls == open_window, "unknown process is not an idle shell"

with rex_launcher(new_sessions=["shy-savanna", "other-client"]) as (invoke, _, _):
    calls, _ = invoke()
    assert not any(call[:2] == ["rex", "kill"] for call in calls), "ambiguous new sessions are never killed"

with rex_launcher(app=False) as (invoke, _, _):
    calls, _ = invoke()
    assert calls == [*start_nvim, ["open", "-a", "Rex"], *open_window]

with rex_launcher() as (invoke, _, temp):
    (temp / "Notes/Obsidian/PKM").rmdir()
    calls, _ = invoke(fail="No such file or directory")
    assert not calls, "a missing local vault must not create a session or open a window"

with rex_launcher(aerospace_failed=True) as (invoke, _, _):
    calls, _ = invoke(fail="AeroSpace unavailable")
    assert not calls, "failed window discovery must not spawn duplicates"

with rex_launcher(window_missing=True) as (invoke, _, _):
    calls, _ = invoke(fail="AeroSpace could not find it")
    assert sum(call[:3] == ["rex", "do", "client.window.new"] for call in calls) == 1
    assert not any(call[:2] in (["aerospace", "focus"], ["rex", "kill"]) for call in calls)

# Holding the same lock simulates a second hotkey while the first is starting.
import fcntl
with rex_launcher() as (invoke, _, temp):
    lock = temp / ".cache/vicinae/obsidian-notes.lock"
    lock.parent.mkdir(parents=True)
    with lock.open("w") as held:
        fcntl.flock(held, fcntl.LOCK_EX)
        calls, _ = invoke()
        assert not calls, "overlapping invocations do nothing"
    calls, _ = invoke()
    assert ["rex", "do", "client.window.new"] in calls, "released locks do not block future launches"

# Alt+T reuses a regular Rex window across workspaces, never the notes window.
other_app = {"window-id": 14, "app-bundle-id": "unrelated.app", "window-title": "project"}
with rex_launcher(command=terminal_command, windows=[notes_window, other_app, *unrelated_windows]) as (invoke, _, _):
    calls, state = invoke()
    assert calls == [["aerospace", "focus", "--window-id", "11"]]
    assert state["focused"] == 11 and "moved" not in state
    calls, _ = invoke()
    assert calls == [["aerospace", "focus", "--window-id", "11"]], "repeated Alt+T reuses the terminal"

# With only notes, or with no Rex windows, create a normal window once.
for existing in [[notes_window, other_app], [other_app], []]:
    with rex_launcher(command=terminal_command, windows=existing) as (invoke, _, _):
        calls, _ = invoke()
        assert calls == [["rex", "do", "client.window.new"]]
        calls, state = invoke()
        assert calls == [["aerospace", "focus", "--window-id", "43"]], "reuse the newly opened terminal"
        assert len(state["windows"]) == len(existing) + 1 and "moved" not in state

with rex_launcher(command=terminal_command, windows=[notes_window], app=False) as (invoke, _, _):
    calls, _ = invoke()
    assert calls == [["rex", "do", "client.window.new"], ["open", "-a", "Rex"]]

with rex_launcher(command=terminal_command, aerospace_failed=True) as (invoke, _, _):
    calls, _ = invoke(fail="AeroSpace unavailable")
    assert not calls, "failed discovery must not open another window"

with rex_launcher(command=terminal_command, focus_failed=True) as (invoke, _, _):
    calls, _ = invoke(fail="Window unavailable")
    assert calls == [["aerospace", "focus", "--window-id", "11"]], "failed focus must not open another window"

# Definitions and bindings share one source, so their IDs cannot drift apart.
fields = {"id", "name", "url", "icon", "app"}
ids = {item["id"] for item in definitions}
assert len(ids) == len(definitions)
assert ids <= set(providers["shortcuts"]["entrypoints"])
for item in definitions:
    assert fields <= set(item)
    for key, value in item.items():
        if key not in fields:
            assert providers["shortcuts"]["entrypoints"][item["id"]][key] == value
# Secret-backed shortcuts are optional and never put their URL in the shared profile.
weekly_id = "sct-a066c2457a04"
webhook = 'https://hooks.example.invalid/webhook/weekly-task-secret?label="quoted"'
secret_data = {"bw_vicinae": {"weekly_tasks_url": webhook}}
definition_template = root / "home/.chezmoitemplates/vicinae-shortcuts.json.tmpl"
assert weekly_id not in ids
for cache in [{}, {"weekly_tasks_url": ""}]:
    assert render(definition_template, "/Users/alice", {"bw_vicinae": cache}) == definitions
with_secret = render(definition_template, "/Users/alice", secret_data)
assert {item["id"] for item in with_secret} == ids | {weekly_id}
weekly = next(item for item in with_secret if item["id"] == weekly_id)
assert weekly["url"] == webhook
secret_profile = render(config / "profile.json.tmpl", "/Users/alice", secret_data)
assert weekly_id in secret_profile["providers"]["shortcuts"]["entrypoints"]
assert "weekly-task-secret" not in json.dumps(secret_profile)

# Render for another user, including a home path needing JSON escaping.
other_home = '/Users/Bob "Test"'
other_profile = render(config / "profile.json.tmpl", other_home)
other_definitions = render(root / "home/.chezmoitemplates/vicinae-shortcuts.json.tmpl", other_home)
assert "/Users/alice" not in json.dumps(other_profile) + json.dumps(other_definitions)
for source in [config / "profile.json.tmpl", root / "home/.chezmoitemplates/vicinae-shortcuts.json.tmpl"]:
    assert "/Users/" not in source.read_text(), "source must not hardcode a username"

# Exercise real chezmoi apply, not just a separately implemented merge.
with tempfile.TemporaryDirectory() as temporary:
    tmp = Path(temporary)
    fixture = tmp / "source"
    shutil.copytree(config, fixture / "dot_config/vicinae")
    shutil.copytree(root / "home/dot_config/aerospace", fixture / "dot_config/aerospace")
    partials = fixture / ".chezmoitemplates"
    partials.mkdir()
    shutil.copy(root / "home/.chezmoitemplates/vicinae-shortcuts.json.tmpl", partials)
    shutil.copytree(root / "home/dot_local/share/vicinae", fixture / "dot_local/share/vicinae")
    (fixture / ".chezmoidata").mkdir()
    shutil.copy(root / "home/.chezmoidata/themes.yml", fixture / ".chezmoidata")
    theme = render("{{ .theme | toJson }}", "/Users/alice")
    (tmp / "config.toml").write_text(f"[data]\ntheme = {json.dumps(theme)}\n")

    no_vault_env = without_vault(tmp)

    def apply(home, *, check=True, dry_run=False, data=None):
        command = [
            "chezmoi", "apply", "--source", str(fixture), "--destination", str(home),
            "--config", str(tmp / "config.toml"), "--persistent-state", str(tmp / "state.boltdb"),
            "--override-data", json.dumps({"chezmoi": {"homeDir": str(home), "os": "darwin"}, **(data or {})}),
            "--no-tty",
        ]
        if dry_run:
            command.append("--dry-run")
        return subprocess.run(command, check=check, capture_output=True, text=True, env=no_vault_env)

    fresh = tmp / "fresh"
    fresh.mkdir()
    apply(fresh, dry_run=True)
    assert not list(fresh.iterdir()), "dry-run must not create application state"
    apply(fresh)
    fresh_settings = fresh / ".config/vicinae/settings.json"
    target = fresh / ".local/share/vicinae/shortcuts/shortcuts.json"
    assert json.loads(fresh_settings.read_text()) == {"imports": ["./profile.json"]}
    assert os.access(fresh / ".local/share/vicinae/scripts/obsidian-daily.sh", os.X_OK)
    assert os.access(fresh / ".config/aerospace/focus-terminal.sh", os.X_OK)
    created = json.loads(target.read_text())
    assert {x["id"] for x in created} == ids
    assert all(x["openCount"] == 0 and isinstance(x["createdAt"], int) and x["createdAt"] > 0 for x in created)
    assert all(x["createdAt"] == x["updatedAt"] for x in created)
    assert target.stat().st_mode & 0o777 == 0o600
    assert fresh_settings.stat().st_mode & 0o777 == 0o600
    before = target.read_bytes()
    apply(fresh)
    assert target.read_bytes() == before, "reapplying must not reset creation times or history"

    # Mutable settings, including explicit theme overrides, stay byte-for-byte local.
    settings_bytes = b'// local settings\n{"imports":["./local.json"],"theme":{"dark":{"name":"local-choice"}},"providers":{"private":{"preferences":{"apiToken":"fixture-secret"}},"shortcuts":{"entrypoints":{"local-private":{"alias":"private"}}}}\n'
    fresh_settings.write_bytes(settings_bytes)
    managed = created[0] | {
        "name": "Old managed name", "url": created[1]["url"], "app": "old-opener",
        "openCount": 17, "createdAt": 10, "updatedAt": 20, "lastUsedAt": 30,
        "futureMetadata": {"keep": True},
    }
    local = {
        "id": "local-private", "name": "Private", "url": "https://private.invalid/work",
        "icon": "local-icon", "app": "local-app", "openCount": 5,
        "createdAt": 1, "updatedAt": 2, "lastUsedAt": 3,
    }
    target.write_text(json.dumps([managed, local]))
    apply(fresh)
    result = {x["id"]: x for x in json.loads(target.read_text())}
    assert result[local["id"]] == local
    assert {key: result[managed["id"]][key] for key in fields} == {key: created[0][key] for key in fields}
    for key in set(managed) - fields:
        assert result[managed["id"]][key] == managed[key], key
    assert fresh_settings.read_bytes() == settings_bytes
    before = target.read_bytes()
    apply(fresh)
    assert target.read_bytes() == before

    # Adding/rotating a cached webhook preserves its stable ID, history, and local settings.
    apply(fresh, data=secret_data)
    records = json.loads(target.read_text())
    weekly = next(item for item in records if item["id"] == weekly_id)
    assert weekly["url"] == webhook
    assert target.stat().st_mode & 0o777 == 0o600
    assert "weekly-task-secret" not in (fresh / ".config/vicinae/profile.json").read_text()
    weekly.update(openCount=9, createdAt=101, updatedAt=202, lastUsedAt=303)
    target.write_text(json.dumps(records))
    original_weekly = weekly.copy()
    apply(fresh, data=secret_data)
    records = json.loads(target.read_text())
    assert sum(item["id"] == weekly_id for item in records) == 1
    assert next(item for item in records if item["id"] == weekly_id) == original_weekly
    replacement = "https://hooks.example.invalid/webhook/replacement-secret"
    apply(fresh, data={"bw_vicinae": {"weekly_tasks_url": replacement}})
    rotated = next(item for item in json.loads(target.read_text()) if item["id"] == weekly_id)
    assert rotated == original_weekly | {"url": replacement}
    before = target.read_bytes()
    apply(fresh, data={"bw_vicinae": {"weekly_tasks_url": ""}})
    assert target.read_bytes() == before, "missing secrets must not erase existing local shortcuts"
    assert fresh_settings.read_bytes() == settings_bytes

    # Reject non-web URLs without leaking the supplied value or changing shortcut data.
    failure = apply(fresh, check=False, data={
        "bw_vicinae": {"weekly_tasks_url": "javascript:weekly-task-secret"},
    })
    assert failure.returncode and "HTTP(S)" in failure.stderr
    assert "weekly-task-secret" not in failure.stdout + failure.stderr
    assert target.read_bytes() == before

    # Independent IDs require explicit reconciliation, not replacement.
    foreign = managed | {"id": "another-macs-id", "url": "~/Downloads"}
    target.write_text(json.dumps([foreign]))
    before = target.read_bytes()
    failure = apply(fresh, check=False)
    assert failure.returncode and "reconcile IDs" in failure.stderr
    assert target.read_bytes() == before and fresh_settings.read_bytes() == settings_bytes

    target.write_text("[broken")
    failure = apply(fresh, check=False)
    assert failure.returncode and target.read_text() == "[broken"

    # cz-vicinae-update copies GUI changes into the template, applies it, and clears the local copies.
    wrapper = tmp / "bin/chezmoi"
    wrapper.write_text("#!/bin/sh\nexec " + shlex.quote(shutil.which("chezmoi")) + ' "$@" ' + shlex.join([
        "--source", str(fixture), "--destination", str(fresh), "--config", str(tmp / "config.toml"),
        "--persistent-state", str(tmp / "state.boltdb"), "--no-tty",
        "--override-data", json.dumps({"chezmoi": {"homeDir": str(fresh), "os": "darwin"}}),
    ]) + "\n")
    wrapper.chmod(0o755)
    profile_file = fresh / ".config/vicinae/profile.json"
    profile = json.loads(profile_file.read_text())
    shortcut_ids = set(profile["providers"]["shortcuts"]["entrypoints"])
    template_owned = {"shortcuts": {"entrypoints": {min(shortcut_ids): {"alias": "gui"}}}}
    comment = "// Written by Vicinae\n\n"
    fresh_settings.write_text(comment + json.dumps({
        "imports": ["./profile.json"],
        "global_shortcuts": profile["global_shortcuts"],
        "launcher_window": {"compact_mode": {"enabled": False}},
        "providers": {"fixture": {"preferences": {"folder": str(fresh / "Notes")}}} | template_owned,
    }))
    before = fresh_settings.read_bytes()
    subprocess.run(
        ["zsh", "-fc", 'source "$1"; cz-vicinae-update', "zsh",
         str(root / "home/dot_config/zsh/exact_private_aliases.d/vicinae.zsh")],
        check=True, capture_output=True, text=True, env={**no_vault_env, "HOME": str(fresh)},
    )
    assert str(fresh) not in (fixture / "dot_config/vicinae/profile.json.tmpl").read_text()
    profile = json.loads(profile_file.read_text())
    assert profile["launcher_window"]["compact_mode"]["enabled"] is False
    assert profile["providers"]["fixture"]["preferences"]["folder"] == str(fresh / "Notes")
    assert set(profile["providers"]["shortcuts"]["entrypoints"]) == shortcut_ids
    text = fresh_settings.read_text()
    assert text.startswith(comment)
    assert json.loads(text[len(comment):]) == {"imports": ["./profile.json"], "providers": template_owned}
    assert (fresh / ".config/vicinae/settings.json.bak").read_bytes() == before

path = config / "executable_install-extensions.py"
spec = importlib.util.spec_from_file_location("installer", path)
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)

def bundle(name="example", extra=None, preferences=None):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as archive:
        archive.writestr("example/package.json", json.dumps({
            "name": name, "commands": [], "preferences": preferences or []
        }))
        archive.writestr("example/index.js", "// fixture, never executed")
        if extra:
            archive.writestr(*extra)
    return data.getvalue()

def rejected(data, destination):
    try:
        installer.extract_bundle(data, destination, "example")
    except ValueError:
        return
    raise AssertionError("unsafe bundle accepted")

with tempfile.TemporaryDirectory() as temporary:
    tmp = Path(temporary)
    installer.extract_bundle(bundle(), tmp / "valid", "example")
    assert (tmp / "valid/index.js").is_file()
    rejected(bundle(name="wrong"), tmp / "wrong")
    rejected(bundle(extra=("../escaped", "no")), tmp / "traversal")
    rejected(bundle(extra=("/absolute", "no")), tmp / "absolute")
    link = zipfile.ZipInfo("example/link")
    link.create_system = 3
    link.external_attr = 0o120777 << 16
    rejected(bundle(extra=(link, "../escaped")), tmp / "symlink")
    rejected(bundle(preferences=[{"name": "apiToken", "type": "textfield"}]), tmp / "token")
    assert not (tmp / "escaped").exists()
    installer.validate_package({
        "name": "example", "preferences": [{"name": "apiToken", "type": "password"}]
    }, "example")
    calls = []
    def fetch(url, limit):
        calls.append(url)
        if url.startswith(installer.API):
            return json.dumps({
                "name": "example",
                "download_url": "https://extensions.raycast-releases.com/fixture",
            }).encode()
        return bundle()
    installer.fetch = fetch
    extension = {"author": "author", "name": "example"}
    assert installer.install(extension, tmp / "extensions").startswith("installed")
    target = tmp / "extensions/store.raycast.example/index.js"
    target.write_text("local edit")
    calls.clear()
    assert installer.install(extension, tmp / "extensions").startswith("already present")
    assert not calls and target.read_text() == "local edit"
    assert not list((tmp / "extensions").glob(".staging-*"))

# The default command is a plan, independent of the real extension inventory.
with tempfile.TemporaryDirectory() as temporary:
    fixture = Path(temporary)
    shutil.copy(path, fixture / path.name)
    (fixture / "extensions.json").write_text(json.dumps([{"author": "fixture", "name": "example"}]))
    result = subprocess.run([sys.executable, str(fixture / path.name)],
                            check=True, capture_output=True, text=True)
    assert result.stdout.startswith("example: planned -> ")
print("Vicinae config and installer ownership, privacy, and safety contracts ok")
PY
