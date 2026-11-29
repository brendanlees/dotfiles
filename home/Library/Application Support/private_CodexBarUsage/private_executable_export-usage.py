#!/usr/bin/env python3
"""Export CodexBar usage JSON into the Hermes inbox so Syncthing delivers it."""

import contextlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

SYNCED_FOLDER = Path.home() / "Agents/hermes/hermes-inbox"
OUTPUT_DIR = SYNCED_FOLDER / "codexbar"
OUTPUT = OUTPUT_DIR / "usage.json"
# Staged beside the synced folder, not inside it, so Syncthing never sees a temp file.
STAGING_DIR = SYNCED_FOLDER.parent
TIMEOUT_SECONDS = 120


def fetch_usage():
    codexbar = shutil.which("codexbar")
    if codexbar is None:
        raise RuntimeError("codexbar not found on PATH")
    # The exit status is ignored: codexbar exits non-zero when one provider
    # fails but still prints every provider's entry.
    result = subprocess.run(
        [codexbar, "usage", "--provider", "both", "--format", "json"],
        capture_output=True,
        timeout=TIMEOUT_SECONDS,
    )
    stderr = result.stderr.decode(errors="replace").strip()
    try:
        usage = json.loads(result.stdout)
    except ValueError as error:
        raise RuntimeError(
            f"codexbar printed no valid JSON (exit {result.returncode}): {stderr or error}"
        ) from error
    if not isinstance(usage, list) or not usage:
        raise RuntimeError(
            f"codexbar printed no provider entries (exit {result.returncode}): {stderr}"
        )
    return result.stdout


def write_atomically(content):
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    STAGING_DIR.mkdir(parents=True, exist_ok=True)
    descriptor, staged = tempfile.mkstemp(
        dir=STAGING_DIR, prefix=".codexbar-usage-", suffix=".tmp"
    )
    try:
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(content)
        # Hermes reads this file through Syncthing, which copies permissions.
        os.chmod(staged, 0o644)
        os.replace(staged, OUTPUT)
    finally:
        with contextlib.suppress(FileNotFoundError):
            os.unlink(staged)


def main():
    try:
        write_atomically(fetch_usage())
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        # On failure the previous file stays in place, so Hermes sees it go stale.
        stamp = datetime.now().astimezone().isoformat(timespec="seconds")
        print(f"{stamp} keeping previous {OUTPUT.name}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
