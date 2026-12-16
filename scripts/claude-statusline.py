#!/usr/bin/env python3
"""Forward Claude Code's status line input and cache its context and quota measurements."""

from contextlib import contextmanager
import json
import math
import os
from pathlib import Path
import re
import shlex
import stat
import sys
import tempfile
import time


@contextmanager
def staged_file(directory, data, mode=0o600):
    file = tempfile.NamedTemporaryFile(dir=directory, prefix=".taskpulse-", delete=False)
    temporary = Path(file.name)
    try:
        with file:
            if file.write(data) != len(data):
                raise OSError("Incomplete TaskPulse write")
            os.fchmod(file.fileno(), mode)
        yield temporary
    finally:
        temporary.unlink(missing_ok=True)


def record_quota(cache, limits):
    if not isinstance(limits, dict):
        return
    windows = {}
    for key in ("five_hour", "seven_day", "spend_limit"):
        window = limits.get(key)
        if not isinstance(window, dict):
            continue
        used = window.get("used_percentage")
        if type(used) not in (int, float) or not 0 <= used <= 100:
            continue
        reset = window.get("resets_at")
        if reset is not None and (type(reset) not in (int, float) or not 0 < reset < 1e11):
            continue
        windows[key] = {"used_percentage": used, "resets_at": reset}
    if windows:
        cache.mkdir(parents=True, mode=0o700, exist_ok=True)
        with staged_file(cache, json.dumps({"observedAt": time.time(), "rate_limits": windows}).encode()) as temporary:
            temporary.replace(cache / ".quota.json")


def record(data):
    payload = json.loads(data)
    session = payload.get("session_id")
    window = payload.get("context_window")
    if not isinstance(session, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", session):
        return
    cache = Path(os.environ.get("TASKPULSE_CLAUDE_CONTEXT_DIR",
                                "~/Library/Caches/local.taskpulse/claude-context")).expanduser()
    try:
        record_quota(cache, payload.get("rate_limits"))
    except OSError:
        pass  # The independent per-session context measurement can still succeed.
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

    cache.mkdir(parents=True, mode=0o700, exist_ok=True)
    with staged_file(cache, json.dumps(sample).encode()) as temporary:
        temporary.replace(cache / f"{session}.json")


CHANGED = "Claude settings changed during setup. Retry the command."
TOO_DEEP = "Claude settings.json is nested too deeply to update safely"


def read_settings(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None, 0o600, None
    if stat.S_ISLNK(info.st_mode):
        raise ValueError("Claude settings.json is a symlink. Configure its status line at the target.")
    if not stat.S_ISREG(info.st_mode):
        raise ValueError("Claude settings.json must be a regular file")
    if not info.st_mode & 0o222 or not os.access(path, os.W_OK):
        raise ValueError("Claude settings.json is read-only")

    def revision(meta):
        return meta.st_dev, meta.st_ino, meta.st_mode, meta.st_nlink, meta.st_mtime_ns, meta.st_ctime_ns

    # Don't follow a symlink or block on a FIFO swapped in after lstat.
    def open_file(name, flags):
        return os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK)

    with open(path, "rb", opener=open_file) as file:
        if revision(os.fstat(file.fileno())) != revision(info):
            raise ValueError(CHANGED)
        raw = file.read()
    if revision(path.lstat()) != revision(info):
        raise ValueError(CHANGED)
    return raw, info.st_mode & 0o777, revision(info)


def parse_settings(raw):
    from decimal import Decimal, InvalidOperation

    def unique_keys(pairs):
        obj = dict(pairs)
        if len(obj) != len(pairs):
            raise ValueError("Claude settings.json contains duplicate keys")
        return obj

    def exact_number(text):
        value = float(text)
        try:
            if math.isfinite(value) and Decimal(text) == Decimal(str(value)):
                return value
        except InvalidOperation:
            pass
        raise ValueError("A number in Claude settings.json cannot be preserved exactly")

    # Bound indentation to 256 bytes per line even on Python versions that
    # can encode thousands of levels, where pretty-printing grows quadratically.
    def check_depth(value, remaining=128):
        if not isinstance(value, (dict, list)):
            return
        if remaining == 0:
            raise ValueError(TOO_DEEP)
        children = value.values() if isinstance(value, dict) else value
        for child in children:
            check_depth(child, remaining - 1)

    data = json.loads(raw, object_pairs_hook=unique_keys, parse_float=exact_number, parse_constant=exact_number)
    if not isinstance(data, dict):
        raise ValueError("Claude settings.json must contain a JSON object")
    check_depth(data)
    return data


def backup_settings(directory, original):
    backup = tempfile.NamedTemporaryFile(dir=directory, prefix="settings.taskpulse-backup-", suffix=".json", delete=False)
    try:
        with backup:
            if backup.write(original) != len(original):
                raise OSError("Incomplete Claude settings backup")
    except BaseException:
        Path(backup.name).unlink(missing_ok=True)
        raise
    print(f"Previous Claude settings saved at {backup.name}")


def wrapped_command(command):
    script = shlex.quote(str(Path(__file__).resolve()))
    marker = "# TaskPulse Claude context"
    bridge = f"if [ -r {script} ]; then /usr/bin/python3 {script}; else /bin/cat; fi"
    silent = f"{marker}\n{bridge} >/dev/null"
    if not command.strip() or command == silent:
        return silent

    def marked(text):
        return text.lstrip().partition("\n")[0].rstrip() == marker

    prefix, suffix = f"{marker}\n({bridge}) | (\n", "\n)"
    if marked(command):
        # Only recognize the exact wrapper emitted for this script location.
        body = command[len(prefix):-len(suffix)]
        if not body.strip() or marked(body) or command != prefix + body + suffix:
            raise ValueError("Unrecognized TaskPulse wrapper or location. Restore the original "
                             "statusLine.command from your backup before retrying --install.")
        command = body
    # Older versions left comment-only groups without a shell statement.
    if all(not line.strip(" \t") or line.lstrip(" \t").startswith("#") for line in command.split("\n")):
        command += "\n:"
    return prefix + command + suffix


def install():
    home = Path(os.environ.get("CLAUDE_CONFIG_DIR", "~/.claude")).expanduser()
    settings = home / "settings.json"
    original, mode, revision = read_settings(settings)
    data = parse_settings(original) if original is not None else {}
    previous = data.get("statusLine", {"type": "command"})
    if not isinstance(previous, dict) or previous.get("type") != "command":
        raise ValueError("The existing statusLine is not a command")
    command = previous.get("command", "")
    if not isinstance(command, str):
        raise ValueError("The existing statusLine command is not text")

    wrapped = wrapped_command(command)
    if wrapped == command:
        print("TaskPulse is already connected to the Claude status line.")
        return
    data["statusLine"] = dict(previous, command=wrapped)
    encoded = (json.dumps(data, ensure_ascii=False, allow_nan=False, indent=2) + "\n").encode()
    home.mkdir(parents=True, mode=0o700, exist_ok=True)
    if original is not None:
        backup_settings(home, original)
    with staged_file(home, encoded, mode) as temporary:
        if original is None:
            os.link(temporary, settings)  # Never overwrite a concurrent first install.
        else:
            # Narrow the race with external editors. This check and rename are separate.
            if read_settings(settings) != (original, mode, revision):
                raise ValueError(CHANGED)
            temporary.replace(settings)
    print("Connected TaskPulse to the Claude status line.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--install"]:
        try:
            install()
        except RecursionError:
            raise SystemExit(TOO_DEEP)
        except (OSError, ValueError) as error:
            raise SystemExit(str(error))
    else:
        raw = sys.stdin.buffer.read()
        try:
            record(raw)
        except (OSError, ValueError, AttributeError, RecursionError):
            # A missing cache or invalid sample must not break the user's status line.
            pass
        try:
            with sys.stdout.buffer as output:
                output.write(raw)
        except BrokenPipeError:
            # The original command may read only a prefix or ignore stdin.
            pass
