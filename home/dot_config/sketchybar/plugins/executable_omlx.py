#!/usr/bin/env python3
"""Show local oMLX activity for the main alias without starting models or recording request content."""

import http.client
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import urlencode

MAIN_ALIAS = "main"
# Popup rows, top to bottom. Keep in step with items/omlx.sh.
ROWS = ("model", "others", "requests", "tokens", "cached", "scope")


class Unavailable(Exception):
    """Local status is unavailable, without exposing responses or credentials."""


class Client:
    def __init__(self):
        try:
            settings = json.loads((Path.home() / ".omlx/settings.json").read_text())
        except FileNotFoundError as error:
            raise Unavailable("Not configured") from error
        self.port = settings.get("server", {}).get("port", 8000)
        if type(self.port) is not int or not 1 <= self.port <= 65535:
            raise ValueError("Invalid local port")
        self.key = settings.get("auth", {}).get("api_key", "")
        if not isinstance(self.key, str):
            raise ValueError("Invalid API key")

    def get(self, path):
        # Deliberately ignore bind host, proxy settings and redirects: credentials
        # must only reach the local oMLX listener, never a remote destination.
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=1.5)
        headers = {"Accept": "application/json"}
        if self.key:
            headers["Authorization"] = "Bearer " + self.key
        try:
            connection.request("GET", path, headers=headers)
            response = connection.getresponse()
            if response.status in (401, 403):
                raise Unavailable("Auth needed")
            if response.status != 200:
                raise Unavailable("Unavailable")
            return json.loads(response.read())
        except ConnectionRefusedError as error:
            raise Unavailable("Offline") from error
        except (OSError, http.client.HTTPException) as error:
            raise Unavailable("Unavailable") from error
        finally:
            connection.close()


def count(data, key):
    value = data[key]
    if type(value) is not int or value < 0:
        raise ValueError("Invalid counter")
    return value


def main_model_id(status):
    """Return the model id oMLX serves under the main alias, or None."""
    for model in status["models"]:
        if model.get("model_alias") == MAIN_ALIAS:
            return model["id"]
    return None


def activity_models(data):
    models = data["active_models"]["models"]
    if not isinstance(models, list):
        raise ValueError("Invalid activity")
    for model in models:
        count(model, "active_requests")
        count(model, "waiting_requests")
        if type(model["is_loading"]) is not bool:
            raise ValueError("Invalid loading state")
    return models


def short_name(model_id):
    """Turn an oMLX model id such as Qwen3.8-27B-UD-Q4_K_M into Qwen3.8 27B."""
    name = re.sub(r"[-_](UD-)?(Q\d\w*|bf16|fp16|\d+bit)$", "", model_id, flags=re.IGNORECASE)
    return re.sub(r"[-_]+", " ", name).strip() or model_id


def activity_label(models):
    active = sum(count(model, "active_requests") for model in models)
    waiting = sum(count(model, "waiting_requests") for model in models)
    if active:
        return f"{active} active", "ACCENT"
    if waiting:
        return f"{waiting} queued", "YELLOW"
    if any(model["is_loading"] for model in models):
        return "Loading", "YELLOW"
    return ("Idle", "GREEN") if models else ("Standby", "MUTED")


def compact(value):
    if value >= 1_000_000:
        return f"{value / 1_000_000:.1f}m"
    if value >= 1_000:
        return f"{value / 1_000:.1f}k"
    return str(value)


def model_line(main_id, main_models):
    if main_id is None:
        return "Alias main · no model assigned"
    if not main_models:
        return f"Alias main · {main_id} · not loaded"
    return f"Alias main · {main_id}"


def others_line(others):
    if not others:
        return "Other models · none"
    return "Other models · " + ", ".join(
        f"{model['id']} · {activity_label([model])[0].lower()}" for model in others
    )


def details(client, main_id, main_models, others):
    rows = [model_line(main_id, main_models), others_line(others)]
    if not main_models:
        return rows + ["Requests · none", "Tokens · unavailable",
                       "Cached input · unavailable",
                       "oMLX is online · models load on demand"]
    model = main_models[0]
    rows.append(f"Requests · {count(model, 'active_requests')} active"
                f" · {count(model, 'waiting_requests')} queued")
    tokens = "Tokens · unavailable"
    cached = "Cached input · unavailable"
    try:
        stats = client.get("/admin/api/stats?" + urlencode({"model": main_id, "scope": "session"}))
        prompt = count(stats, "total_prompt_tokens")
        completion = count(stats, "total_completion_tokens")
        cached_tokens = count(stats, "total_cached_tokens")
        tokens = f"Tokens · {compact(prompt)} in · {compact(completion)} out"
        # Cached tokens are a subset of input, not additional usage.
        cached = f"Cached input · {compact(cached_tokens)}"
    except (Unavailable, OSError, ValueError, KeyError, TypeError, AttributeError):
        pass  # Activity stays useful if the optional token endpoint fails.
    return rows + [tokens, cached, "Session · since server restart or stats reset"]


def sketchybar(*args):
    return subprocess.check_output(["sketchybar", *args], text=True)


def paint(name, label, color, lines):
    args = ["--set", "omlx", "drawing=on", "label=" + name + " · " + label,
            "icon.color=" + os.environ[color]]
    for row, line in zip(ROWS, lines):
        args += ["--set", "omlx." + row, "label=" + line]
    sketchybar(*args)


def main():
    sender = os.environ.get("SENDER", "")
    if sender == "mouse.exited.global":
        sketchybar("--set", "omlx", "popup.drawing=off")
        return
    item = json.loads(sketchybar("--query", "omlx"))
    showing = item["popup"]["drawing"] in ("on", True)
    if sender in ("mouse.clicked", "omlx_toggle"):
        # A shortcut must not reveal a hidden, unavailable service. Polling
        # restores the item automatically when local activity responds again.
        if item["geometry"]["drawing"] not in ("on", True):
            return
        sketchybar("--set", "omlx", "popup.drawing=" + ("off" if showing else "on"))
        if showing:
            return
        showing = True

    try:
        client = Client()
        main_id = main_model_id(client.get("/v1/models/status"))
        models = activity_models(client.get("/admin/api/activity"))
        main_models = [model for model in models if model["id"] == main_id]
        others = [model for model in models if model["id"] != main_id]
        if main_id is None:
            name, label, color = "main", "Not set", "MUTED"
        else:
            name = short_name(main_id)
            label, color = activity_label(main_models)
        lines = details(client, main_id, main_models, others) if showing else []
    except (Unavailable, OSError, ValueError, KeyError, TypeError, AttributeError):
        sketchybar("--set", "omlx", "drawing=off", "popup.drawing=off")
        return
    paint(name, label, color, lines)


if __name__ == "__main__":
    main()
