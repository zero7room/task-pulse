"""Exercise a private copy of the Claude bridge with synthetic settings and commands."""
from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import runpy
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
from unittest.mock import patch


def check(home):
    config, cache = home / "config", home / "cache"
    settings = config / "settings.json"
    script = home / "TaskPulse 'test' 状态栏.py"
    shutil.copyfile(Path(__file__).resolve().parents[1] / "claude-statusline.py", script)
    os.environ.clear()
    os.environ.update(HOME=str(home), TMPDIR=str(home), PATH="/usr/bin:/bin", PYTHONNOUSERSITE="1",
                      CLAUDE_CONFIG_DIR=str(config), TASKPULSE_CLAUDE_CONTEXT_DIR=str(cache))

    def run(*args, raw=b""):
        return subprocess.run(args, input=raw, capture_output=True, timeout=10, cwd=home)

    def install(success=True):
        result = run(sys.executable, "-ISB", script, "--install")
        assert (result.returncode == 0) == success and b"Traceback" not in result.stderr, result

    def forward(raw):
        command = json.loads(settings.read_bytes())["statusLine"]["command"]
        assert command.startswith("# TaskPulse Claude context\n")
        result = run("/bin/bash", "-o", "pipefail", "-c", command, raw=raw)
        return result.returncode, result.stdout, result.stderr

    def backups():
        return set(config.glob("settings.taskpulse-backup-*.json"))

    def mode(path):
        return stat.S_IMODE(path.stat().st_mode)

    install()
    assert mode(settings) == 0o600 and not backups()
    payload = b'{"session_id":"test","context_window":{"used_percentage":20.5},"secret":"private"}\r\n'
    assert forward(payload) == (0, b"", b"")
    sample = cache / "test.json"
    measure = json.loads(sample.read_bytes())
    assert mode(sample) == 0o600 and set(measure) == {"percent", "observedAt"} and measure["percent"] == 21

    quota = cache / ".quota.json"
    assert not quota.exists()
    limits = {"five_hour": {"used_percentage": 0, "resets_at": 1_800_000_000, "ignored": "private"},
              "seven_day": {"used_percentage": 95.2},
              "spend_limit": {"used_percentage": 23, "used_usd": 34, "period": "month"},
              "ignored": "private"}
    entry = {"session_id": "test", "rate_limits": limits, "ignored": "private"}
    assert forward(json.dumps(entry).encode()) == (0, b"", b"")
    assert mode(quota) == 0o600 and json.loads(sample.read_bytes()) == measure
    cached = json.loads(quota.read_bytes())
    assert set(cached) == {"observedAt", "rate_limits"} and cached["rate_limits"] == {
        "five_hour": {"used_percentage": 0, "resets_at": 1_800_000_000},
        "seven_day": {"used_percentage": 95.2, "resets_at": None},
        "spend_limit": {"used_percentage": 23, "resets_at": None}}
    for invalid in (None, [], {"five_hour": {"used_percentage": True}, "seven_day": {"used_percentage": 101}},
                    {"five_hour": {"used_percentage": 10, "resets_at": "bad"}}):
        assert forward(json.dumps(dict(entry, rate_limits=invalid)).encode()) == (0, b"", b"")
        assert json.loads(quota.read_bytes()) == cached
    print("PASS Claude 状态栏独立保存额度和重置时间，保留真实零读数，忽略错误值和身份信息")

    previous = {"type": "command", "padding": 2, "command": "/bin/cat\nprintf old >&2\nexit 7"}
    data = {"statusLine": previous, "theme": ["中文", 0.1, 9007199254740993]}
    raw = json.dumps(data).encode() + b"\r\n"
    settings.write_bytes(raw)
    settings.chmod(0o640)
    install()
    installed = settings.read_bytes()
    actual = json.loads(installed)
    actual["statusLine"]["command"] = previous["command"]
    assert actual == data and mode(settings) == 0o640
    install()
    backup, = backups()
    assert settings.read_bytes() == installed and mode(backup) == 0o600 and backup.read_bytes() == raw
    deep = b"[" * 1500 + b"0" + b"]" * 1500
    for body in (payload, deep, b"\x00\xff\r\n"):
        assert forward(body) == (7, body, b"old")
    for command in ("# comment only\n  # again", 'printf "%s" "$_"'):
        settings.write_bytes(json.dumps({"statusLine": dict(previous, command=command)}).encode())
        install()
        expected = run("/bin/bash", "-o", "pipefail", "-c", command)
        assert forward(b"x" * 200000) == (0, expected.stdout, b"")
    print("PASS Claude 状态栏保留设置、权限、原命令输出和退出码，兼容深层输入及提前关闭管道")

    # Keep the historical template independent of the current installer.
    path = shlex.quote(str(script))
    legacy = (f"# TaskPulse Claude context\n(if [ -r {path} ]; then /usr/bin/python3 {path}; "
              "else /bin/cat; fi) | (\n")
    comments = legacy + "# old\n\t# 注释\n)"
    original = json.dumps({"statusLine": dict(previous, command=comments)}).encode() + b"\r\n"
    settings.write_bytes(original)
    saved = backups()
    install()
    backup, = backups() - saved
    assert backup.read_bytes() == original and mode(backup) == 0o600 and mode(settings) == 0o640
    sample.unlink()
    assert forward(payload) == (0, b"", b"") and sample.is_file()
    repaired = settings.read_bytes()
    assert json.loads(repaired)["statusLine"] == dict(previous, command=comments[:-2] + "\n:\n)")
    saved = backups()
    install()
    assert settings.read_bytes() == repaired and backups() == saved
    for command, success in ((legacy + "printf ok\n)", True), (comments + "\n# custom", False),
                             (comments.replace(" | (", " |  ("), False), (" " + comments, False),
                             (comments.replace(path, "/other/bridge.py"), False)):
        existing = json.dumps({"statusLine": dict(previous, command=command)}).encode() + b"\r\n"
        settings.write_bytes(existing)
        install(success)
        assert settings.read_bytes() == existing and backups() == saved
    print("PASS 同路径旧版纯注释命令修复后可缓存，正常包装及手工修改的设置保留原始字节")

    saved = backups()
    for invalid in (b'[]', b'{"x":NaN}', b'{"x":1e400}', b'{"x":9007199254740993.0}',
                    b'{"x":' + b'[' * 128 + b'0' + b']' * 128 + b'}',
                    b'{"a":{"x":1,"\\u0078":2}}', b'{"x":' + deep + b'}'):
        settings.write_bytes(invalid)
        install(False)
        assert settings.read_bytes() == invalid
    settings.write_bytes(raw)
    settings.chmod(0o400)
    install(False)
    assert settings.read_bytes() == raw and mode(settings) == 0o400
    other = home / "original"
    settings.rename(other)
    settings.symlink_to(other)
    install(False)
    assert settings.is_symlink() and other.read_bytes() == raw
    settings.unlink()
    os.mkfifo(settings)
    install(False)
    assert settings.is_fifo() and backups() == saved
    settings.unlink()

    # Inject failures at file creation so the last-minute checks run deterministically.
    setup = runpy.run_path(str(script))["install"]
    create = tempfile.NamedTemporaryFile
    for case in ("create", "edit", "replace", "chmod", "backup"):
        if case != "create":
            settings.write_bytes(raw)
            settings.chmod(0o600)
        edited = b'{"editor":"changed"}'

        def interrupt(**kwargs):
            file = create(**kwargs)
            if case == "backup" and kwargs["prefix"].startswith("settings.taskpulse-backup-"):
                write = file.write
                file.write = lambda data: write(data[:1])
            elif kwargs["prefix"] == ".taskpulse-":
                if case in ("create", "edit"):
                    settings.write_bytes(edited)
                elif case == "replace":
                    replacement = home / "replacement"
                    replacement.write_bytes(raw)
                    replacement.chmod(0o600)
                    replacement.replace(settings)
                elif case == "chmod":
                    settings.chmod(0o640)
            return file

        saved = backups()
        with patch.object(tempfile, "NamedTemporaryFile", interrupt), redirect_stdout(io.StringIO()) as output:
            try:
                setup()
            except (OSError, ValueError):
                pass
            else:
                raise AssertionError(case)
        assert settings.read_bytes() == (edited if case in ("create", "edit") else raw), case
        if case == "chmod":
            assert mode(settings) == 0o640
        assert not list(config.glob(".taskpulse-*"))
        if case in ("create", "backup"):
            assert backups() == saved and not output.getvalue()
        else:
            backup, = backups() - saved
            assert backup.read_bytes() == raw and mode(backup) == 0o600
    print("PASS Claude 设置不可安全更新时保留原文件或并发编辑，不残留半份备份")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as scratch:
        check(Path(scratch).resolve())
