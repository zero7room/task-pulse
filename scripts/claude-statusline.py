#!/usr/bin/env python3
"""Forward Claude Code's status line input and cache its context measurements."""

import json
import math
import os
from pathlib import Path
import re
import shlex
import sys
import tempfile
import time


def atomic_write(path, data, mode=0o600):
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".taskpulse-", delete=False) as file:
        temporary = Path(file.name)
        try:
            os.fchmod(file.fileno(), mode)
            file.write(data)
            file.close()
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def record(data):
    payload = json.loads(data)
    session = payload.get("session_id")
    window = payload.get("context_window")
    if not isinstance(session, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", session):
        return
    if not isinstance(window, dict):
        return

    # A null used_percentage also clears the old measurement while Claude waits
    # for post-compaction usage. Keep the model ID to match the reported window.
    sample = {"observedAt": time.time()}
    model = payload.get("model")
    model_id = model.get("id") if isinstance(model, dict) else None
    if isinstance(model_id, str) and re.fullmatch(r"[A-Za-z0-9_./:@\[\]-]{1,160}", model_id):
        sample["modelID"] = model_id
    capacity = window.get("context_window_size")
    if type(capacity) is int and 0 < capacity <= sys.maxsize:
        sample["window"] = capacity
    percent = window.get("used_percentage")
    if type(percent) in (int, float) and 0 <= percent <= 100 and math.isfinite(percent):
        sample["percent"] = int(percent + 0.5)
        counts = window.get("current_usage")
        if isinstance(counts, dict):
            components = [counts.get(key, 0) for key in (
                "input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"
            )]
            if all(type(count) is int and count >= 0 for count in components) and sum(components) <= sys.maxsize:
                sample["tokens"] = sum(components)

    cache = Path(os.environ.get("TASKPULSE_CLAUDE_CONTEXT_DIR",
                                "~/Library/Caches/local.taskpulse/claude-context")).expanduser()
    cache.mkdir(parents=True, mode=0o700, exist_ok=True)
    atomic_write(cache / f"{session}.json", json.dumps(sample).encode())


def install():
    home = Path(os.environ.get("CLAUDE_CONFIG_DIR", "~/.claude")).expanduser()
    settings = home / "settings.json"
    if settings.is_symlink():
        raise ValueError("Claude settings.json is a symlink; configure its status line at the target")
    original = settings.read_bytes() if settings.exists() else None
    data = json.loads(original) if original is not None else {}
    previous = data.get("statusLine", {"type": "command"})
    if not isinstance(previous, dict) or previous.get("type") != "command":
        raise ValueError("The existing statusLine is not a command")
    command = previous.get("command", "")
    if not isinstance(command, str):
        raise ValueError("The existing statusLine command is not text")

    script = shlex.quote(str(Path(__file__).resolve()))
    marker = "# TaskPulse Claude context"
    filter_command = f"if [ -r {script} ]; then /usr/bin/python3 {script}; else /bin/cat; fi"
    if command.startswith(marker + "\n"):
        if filter_command not in command:
            raise ValueError("Claude is already configured for a different TaskPulse location")
        print("TaskPulse is already connected to the Claude status line.")
        return
    forwarded = f"({filter_command}) | (\n{command}\n)" if command.strip() else f"{filter_command} >/dev/null"
    data["statusLine"] = dict(previous, command=f"{marker}\n{forwarded}")
    home.mkdir(parents=True, mode=0o700, exist_ok=True)
    if original is not None:
        with tempfile.NamedTemporaryFile(dir=home, prefix="settings.taskpulse-backup-", suffix=".json", delete=False) as backup:
            backup.write(original)
            print(f"Previous Claude settings saved at {backup.name}")
    if (settings.read_bytes() if settings.exists() else None) != original:
        raise ValueError("Claude settings changed during setup; retry the command")
    mode = settings.stat().st_mode & 0o777 if original is not None else 0o600
    atomic_write(settings, (json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode(), mode)
    print("Connected TaskPulse to the Claude status line.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--install"]:
        try:
            install()
        except (OSError, ValueError) as error:
            raise SystemExit(str(error))
    else:
        raw = sys.stdin.buffer.read()
        try:
            record(raw)
        except (OSError, ValueError, AttributeError):
            # A missing cache or invalid sample must not break the user's status line.
            pass
        sys.stdout.buffer.write(raw)
