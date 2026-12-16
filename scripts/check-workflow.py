"""Exercise the packaged workflow without installing an app or contacting the user's daemon."""
import json
import os
from datetime import datetime, timezone
from pathlib import Path
import select
import shutil
import socket
import sqlite3
import subprocess
import sys
import tempfile
import uuid

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(dir=root / ".build") as scratch:
    home = Path(scratch)
    subprocess.run([sys.executable, "-ISB", root / "scripts/checks/ClaudeStatusLineChecks.py"],
                   cwd=home, env={"HOME": scratch, "TMPDIR": scratch, "PATH": "/usr/bin:/bin"}, check=True)
    (home / "sessions").mkdir()
    agy = home / "antigravity-cli"
    desktop = home / "antigravity"
    presence = agy / "presence"
    presence.mkdir(parents=True)
    desktop_presence = desktop / "presence"
    desktop_presence.mkdir(parents=True)
    env = dict(os.environ, TASKPULSE_CODEX_HOME=scratch, TASKPULSE_CLAUDE_HOME=scratch,
               TASKPULSE_AGY_DIR=str(agy), TASKPULSE_AGY_DESKTOP_DIR=str(desktop), TASKPULSE_DAEMON_SOCK="control.sock")
    binary = root / ".build/debug/TaskPulse"

    def snapshot(**overrides):
        return json.loads(subprocess.check_output([binary, "--snapshot"], env=dict(env, **overrides)))

    def local_tasks(snap=None):
        snap = snapshot() if snap is None else snap
        assert snap["count"] == len(snap["tasks"])
        return [row for row in snap["tasks"] if Path(row["cwd"]).resolve() == home.resolve()]

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
        # A relative socket name also works in long checkout paths.
        os.chdir(home)
        listener.bind("control.sock")
        listener.listen(1)
        snap = snapshot()
        assert not local_tasks(snap) and snap["daemon"] == "未使用"
        assert not select.select([listener], [], [], 0)[0]
        print("PASS 无守护进程持锁时快照标未使用，监听套接字未收到连接")

    # Real process descriptors and SQLite WAL, with no CLI login or model call.
    helper = home / "agy"
    subprocess.run(["/usr/bin/cc", "-x", "c", "-", "-o", helper], input=b"""
        #include <fcntl.h>
        #include <stdio.h>
        #include <sys/file.h>

        int main(int argc, char **argv) {
            for (int i = 1; i < argc; ++i) {
                int fd = open(argv[i], O_RDONLY);
                if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB) != 0) return 1;
            }
            puts("ready");
            fflush(stdout);
            getchar();
            return 0;
        }
    """, check=True)
    desktop_helper = home / "Antigravity.app/Contents/Resources/bin/language_server"
    desktop_helper.parent.mkdir(parents=True)
    shutil.copy2(helper, desktop_helper)
    main, second, child, stale = (str(uuid.uuid4()) for _ in range(4))
    paths = [presence / (id + ".lock") for id in [main, second, stale]]
    for path in paths:
        path.touch()

    def transcript(id, *steps, directory=agy):
        path = directory / "brain" / id / ".system_generated/logs/transcript.jsonl"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("".join(json.dumps(item) + "\n" for item in steps))

    t = datetime.now(timezone.utc).replace(microsecond=0).isoformat()
    input_step = dict(type="USER_INPUT", status="DONE", created_at=t,
                      content="<USER_REQUEST>\n检查 AGI CLI\n第二行\n</USER_REQUEST>\n<ADDITIONAL_METADATA>内部设置</ADDITIONAL_METADATA>")
    command = dict(type="PLANNER_RESPONSE", status="DONE", created_at=t, model="gemini-4-neon-high", input_tokens=2_000,
                   cache_read_tokens=10_000, tool_calls=[dict(name="run_command", args={"CommandLine": "make check"})])

    def initialize(db, rows):
        db.execute("pragma journal_mode=wal")
        db.execute("""
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY, title TEXT, preview TEXT, workspace_uris TEXT, status TEXT,
                parent_conversation_id TEXT, last_user_input_time TEXT, last_modified_time TEXT,
                killed INTEGER DEFAULT 0, not_fully_idle INTEGER DEFAULT 0
            )
        """)
        db.executemany("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?,?,0,0)", [
            (id, "", title, json.dumps([home.as_uri()]), "CASCADE_RUN_STATUS_IDLE", parent, t, t)
            for id, title, parent in rows
        ])
        db.commit()

    def status(db, state, *ids):
        db.executemany("UPDATE conversation_summaries SET status = ? WHERE conversation_id = ?",
                       [("CASCADE_RUN_STATUS_" + state, id) for id in ids])
        db.commit()

    broken = home / "unlistable"
    broken.write_text("")
    with sqlite3.connect(agy / "conversation_summaries.db") as db:
        initialize(db, [(main, "会话一", ""), (second, "会话二", ""), (child, "子任务", main), (stale, "残留", "")])
        status(db, "RUNNING", stale)
        with subprocess.Popen([helper, *paths[:2]], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              start_new_session=True) as host:
            try:
                assert host.stdout.readline().strip() == b"ready"
                assert not local_tasks()
                status(db, "RUNNING", main, second, child)
                transcript(main, input_step, command)
                transcript(second, input_step, {**command, "model": "unknown-example-model"})
                transcript(child, {**input_step, "content": "核对测试结果"})
                rows = {r["threadId"]: r for r in local_tasks()}
                assert set(rows) == {"agy/" + id for id in (main, second, child)}, rows.keys()
                row = rows["agy/" + main]
                assert row["agent"] == "agy" and row["pid"] == host.pid and row["hosting"] == "exec"
                assert row["title"] == "检查 AGI CLI" and row["controls"] == []
                assert row["contextUsage"] == {"usedTokens": 12_000, "windowTokens": 524_288, "percent": 2, "estimated": True}
                assert rows["agy/" + second]["contextUsage"] == {"usedTokens": 12_000}
                assert row["steps"][-1]["kind"] == "command" and "make check" in row["activity"]
                assert rows["agy/" + child]["source"] == "子代理" and rows["agy/" + child]["title"] == "核对测试结果"
                assert "pid" not in rows["agy/" + child]
                transcript(main, input_step, command, dict(type="GENERIC", status="WAITING", created_at=t))
                assert next(r for r in local_tasks() if r["threadId"] == "agy/" + main)["waiting"]
                status(db, "IDLE", main, child)
                assert [r["threadId"] for r in local_tasks()] == ["agy/" + second]
                status(db, "CANCELING", second)
                assert local_tasks()[0]["activity"] == "正在取消"

                # The desktop can import CLI summaries with the same conversation ID.
                desktop_lock = desktop_presence / (second + ".lock")
                desktop_lock.touch()
                with sqlite3.connect(desktop / "conversation_summaries.db") as desktop_db:
                    initialize(desktop_db, [(second, "桌面会话", ""), (main, "仅 CLI 进程持锁", "")])
                    status(desktop_db, "RUNNING", second, main)
                    assert [r["threadId"] for r in local_tasks()] == ["agy/" + second]
                    transcript(second, {**input_step, "content": "检查桌面会话"},
                               dict(type="GENERIC", status="WAITING", created_at=t), directory=desktop)
                    with subprocess.Popen([desktop_helper, desktop_lock, paths[2]],
                                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                          start_new_session=True) as desktop_host:
                        try:
                            assert desktop_host.stdout.readline().strip() == b"ready"
                            rows = {r["threadId"]: r for r in local_tasks()}
                            assert set(rows) == {"agy/" + second, "agy-desktop/" + second}, rows.keys()
                            row = rows["agy-desktop/" + second]
                            assert row["pid"] == desktop_host.pid and row["hosting"] == "client" and row["agent"] == "agy"
                            assert row["title"] == "检查桌面会话" and row["waiting"] and row["controls"] == []
                            assert row["source"] == "Antigravity · 客户端"
                            partial = snapshot(TASKPULSE_AGY_DIR=str(broken))
                            assert not partial["agyReadable"] and partial["count"] is None
                            assert [r["threadId"] for r in partial["tasks"]] == ["agy-desktop/" + second]
                            status(desktop_db, "IDLE", second)
                            assert [r["threadId"] for r in local_tasks()] == ["agy/" + second]
                            status(desktop_db, "RUNNING", second)
                        finally:
                            desktop_host.stdin.close()
                    assert [r["threadId"] for r in local_tasks()] == ["agy/" + second]
            finally:
                host.stdin.close()
        assert not local_tasks()
    partial = snapshot(TASKPULSE_AGY_DESKTOP_DIR=str(broken))
    assert not partial["agyReadable"] and partial["count"] is None and partial["claudeReadable"]
    print("PASS AGI CLI 对话从实时 SQLite 和进程归属读取，覆盖并行会话、子任务、等待、结束、退出与读不到")
    print("PASS Antigravity 桌面端单独核对会话锁，覆盖与 CLI 同时运行、等待、空闲、退出和数据库读不到")
    # Link the same Core module that SwiftPM built. These probes substitute the kernel
    # inventory or the lock scanner, never a live Codex process.
    plan = json.loads((root / ".build/debug/description.json").read_text())
    core = next(c for c in plan["swiftCommands"].values() if c["moduleName"] == "TaskPulseCore")
    args = core["otherArguments"]
    swift = [core["executable"], "-parse-as-library", "-warnings-as-errors"]
    for flag in ["-sdk", "-target", "-package-name"]:
        swift.extend([flag, args[args.index(flag) + 1]])
    swift.extend(["-I", Path(core["moduleOutputPath"]).parent, *core["objects"]])
    for probe, sources in [("ProcessCache", ["LockScanner"]),
                           ("BoardChecks", ["SystemResources", "UI/AgentColumn", "UI/PanelInteraction"]), ("CollectorChecks", ["Collector", "ClaudeCollector", "DaemonClient", "RolloutCatalog"])]:
        binary = home / probe
        inputs = [root / "Sources/TaskPulse" / f"{name}.swift" for name in sources]
        subprocess.run([*swift, *inputs, root / f"scripts/checks/{probe}.swift", "-o", binary], check=True)
        subprocess.run([binary], cwd=root, check=True)

    # Exercise SwiftUI's actual mount/unmount lifecycle with an invisible local window.
    app_objects = []
    for module in ["TaskPulseLAN", "TaskPulseKit", "TaskPulse"]:
        command = next(c for c in plan["swiftCommands"].values() if c["moduleName"] == module)
        app_objects.extend(o for o in command["objects"] if not o.endswith("/Launcher.swift.o"))
    probe = home / "ConsolePanelChecks"
    subprocess.run([*swift, *app_objects, root / "scripts/checks/ConsolePanelChecks.swift", "-o", probe], check=True)
    # The mounted panel uses isolated quota fixtures and must stay offline even with a saved preference.
    subprocess.run([probe, "-quotaOnline", "NO"], cwd=root, check=True,
                   env={k: v for k, v in os.environ.items() if k != "TASKPULSE_UI_DEMO"})

    # Verify a stateful Collector reports an agy interrupted row when a host exits while DB stays RUNNING.
    agy_probe_src = home / "AGYInterruptedProbe.swift"
    agy_probe_src.write_text("""
import Darwin
import Foundation
import TaskPulseCore
@testable import TaskPulse

@main enum AGYInterruptedProbe {
    static func main() {
        let env = ProcessInfo.processInfo.environment
        guard let target = env["CHECK_AGY_TARGET"], let stale = env["CHECK_AGY_STALE"] else {
            fatalError("missing CHECK_AGY_TARGET or CHECK_AGY_STALE")
        }
        let collector = Collector(environment: env)
        let first = collector.collect()
        precondition(first.tasks.contains { $0.threadId == target && $0.agent == .agy }, "expected running agy task")
        precondition(!first.interrupted.contains { $0.threadId == target || $0.threadId == stale }, "unexpected initial interrupted")
        print("ready")
        fflush(stdout)
        _ = readLine()
        let after = collector.collect()
        precondition(!after.tasks.contains { $0.threadId == target }, "task should leave running after host exit")
        let lost = after.interrupted.first { $0.threadId == target }
        precondition(lost?.agent == .agy && lost?.reason == "进程已退出，未正常结束", "expected agy interrupted row")
        precondition(!after.interrupted.contains { $0.threadId == stale }, "stale row must not enter interrupted")
        print("PASS Antigravity 宿主退出且数据库仍为 RUNNING 时进入异常中断区，残留行不误报")
    }
}
""")
    agy_probe = home / "AGYInterruptedProbe"
    subprocess.run([*swift, *app_objects, agy_probe_src, "-o", agy_probe], check=True)
    with sqlite3.connect(agy / "conversation_summaries.db") as db:
        status(db, "RUNNING", main, stale)
        status(db, "IDLE", second, child)
        with subprocess.Popen([helper, paths[0]], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              start_new_session=True) as live_host:
            try:
                assert live_host.stdout.readline().strip() == b"ready"
                probe_env = dict(env, CHECK_AGY_TARGET="agy/" + main, CHECK_AGY_STALE="agy/" + stale)
                with subprocess.Popen([agy_probe], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      env=probe_env, cwd=root) as probe_proc:
                    try:
                        assert probe_proc.stdout.readline().strip() == b"ready"
                        live_host.stdin.close()
                        assert live_host.wait() == 0
                        probe_proc.stdin.write(b"go\n")
                        probe_proc.stdin.flush()
                        probe_proc.stdin.close()
                        out = probe_proc.stdout.read().decode()
                        assert probe_proc.wait() == 0, out
                        print(out.strip())
                    finally:
                        if probe_proc.poll() is None:
                            probe_proc.kill()
            finally:
                if live_host.poll() is None:
                    live_host.stdin.close()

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
