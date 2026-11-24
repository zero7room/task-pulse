"""Exercise the packaged workflow without installing an app or contacting the user's daemon."""
import json
import os
from pathlib import Path
import select
import socket
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(dir=root / ".build") as scratch:
    home = Path(scratch)
    (home / "sessions").mkdir()
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
        # A relative socket name also works in long checkout paths.
        os.chdir(home)
        listener.bind("control.sock")
        listener.listen(1)
        env = dict(os.environ, TASKPULSE_CODEX_HOME=scratch, TASKPULSE_CLAUDE_HOME=scratch, TASKPULSE_DAEMON_SOCK="control.sock")
        output = subprocess.check_output([root / ".build/debug/TaskPulse", "--snapshot"], env=env)
        snapshot = json.loads(output)
        assert snapshot["count"] == 0 and snapshot["daemon"] == "未使用"
        assert not select.select([listener], [], [], 0)[0]
        print("PASS 无守护进程持锁时快照标未使用，监听套接字未收到连接")
    # Link the same Core module that SwiftPM built. These probes substitute the kernel
    # inventory or the lock scanner, never a live Codex process.
    plan = json.loads((root / ".build/debug/description.json").read_text())
    core = next(c for c in plan["swiftCommands"].values() if c["moduleName"] == "TaskPulseCore")
    args = core["otherArguments"]
    swift = [core["executable"], "-parse-as-library", "-warnings-as-errors"]
    for flag in ["-sdk", "-target", "-package-name"]:
        swift.extend([flag, args[args.index(flag) + 1]])
    swift.extend(["-I", Path(core["moduleOutputPath"]).parent, *core["objects"]])
    for probe, sources in [("ProcessCache", ["LockScanner"]), ("CollectorChecks", ["Collector", "ClaudeCollector", "DaemonClient", "RolloutCatalog"])]:
        binary = home / probe
        inputs = [root / "Sources/TaskPulse" / f"{name}.swift" for name in sources]
        subprocess.run([*swift, *inputs, root / f"scripts/checks/{probe}.swift", "-o", binary], check=True)
        subprocess.run([binary], cwd=root, check=True)

    # Inspect the commands Make would execute. The destination contains a space.
    preview = subprocess.check_output(["make", "-ns", "install", f"HOME={scratch}/example user"], cwd=root, text=True)
    target = f"{scratch}/example user/Applications"
    assert preview.splitlines()[-3:] == [
        f'mkdir -p "{target}"',
        f'rm -rf "{target}/TaskPulse.app"',
        f'cp -R build/TaskPulse.app "{target}/TaskPulse.app"',
    ]
    assert not Path(target).exists()
    print("PASS install 演练只替换目标目录下的同名应用，未实际安装")
    os.chdir(root)
