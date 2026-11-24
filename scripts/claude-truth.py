#!/usr/bin/env python3
"""Independent, read-only truth for Claude Code tasks (003). Compares with `TaskPulse --snapshot`.

Usage: claude-truth.py [snapshot.json]   (reads ~/.claude or $TASKPULSE_CLAUDE_HOME; never writes there)
Process identity comes from `ps` (not libproc) and the transcript is scanned in full (not from the tail).
"""
import datetime, glob, json, os, re, subprocess, sys

home = os.path.expanduser(os.environ.get("TASKPULSE_CLAUDE_HOME") or os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude")

def iso(s):
    return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()

def lstart(pid):
    r = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True,
                       env={**os.environ, "LC_ALL": "C", "TZ": "UTC"})
    return " ".join(r.stdout.split()) or None

def transcript(sid):
    hits = glob.glob(os.path.join(home, "projects", "*", sid + ".jsonl"))
    if not hits:
        return None
    turn = None; ai = custom = None
    for raw in open(hits[0], "rb"):
        try: d = json.loads(raw)
        except Exception: continue
        t = d.get("type")
        if t == "ai-title": ai = d.get("aiTitle"); continue
        if t == "custom-title": custom = d.get("customTitle"); continue
        if d.get("isSidechain"): continue
        if t == "user" and d.get("turnPosition"):
            p = d["turnPosition"]; tid = f"{p.get('promptIndex', 0)}/{p.get('turnIndex', 0)}"
            if not turn or turn["id"] != tid:
                turn = {"id": tid, "start": iso(d["timestamp"]), "ended": False, "agents": 0}
        if turn and t == "system" and d.get("subtype") == "turn_duration":
            turn["ended"] = True; turn["agents"] = d.get("pendingBackgroundAgentCount") or 0
    return {"turn": turn, "ai": ai, "custom": custom}

truth = []
for path in sorted(glob.glob(os.path.join(home, "sessions", "*.json"))):
    if not re.fullmatch(r"\d+\.json", os.path.basename(path)): continue
    r = json.load(open(path))
    alive = r.get("procStart") is not None and lstart(r["pid"]) == " ".join(r["procStart"].split())
    task = not r.get("spare") and r.get("kind", "interactive") in ("interactive", "bg")
    running = r.get("status") in ("busy", "waiting")
    tr = transcript(r["sessionId"]) if task and running else None
    turn = tr and tr["turn"]
    counted = task and running and alive and not (
        r.get("status") == "waiting" and r.get("waitingFor") == "dialog open" and (not turn or turn["ended"]))
    truth.append({"sessionId": r["sessionId"], "pid": r["pid"], "status": r.get("status"), "alive": alive,
                  "counted": counted, "waiting": r.get("status") == "waiting",
                  "startedAt": turn["start"] if turn else None, "turnId": turn["id"] if turn else None,
                  "ended": turn["ended"] if turn else None, "agents": turn["agents"] if turn else None,
                  "aiTitle": tr and tr["ai"]})

snap = json.load(open(sys.argv[1])) if len(sys.argv) > 1 else None
rows = {t["threadId"]: t for t in (snap or {}).get("tasks", []) if t.get("agent") == "claude"}
ok = True
print(f"{'session':10} {'pid':>6} {'status':8} {'alive':5} {'count':5} {'truth start':>15} {'snapshot':>15} turn")
for t in truth:
    row = rows.pop(t["sessionId"], None)
    match = (row is not None) == t["counted"] and (row is None or (
        row["pid"] == t["pid"] and row["waiting"] == t["waiting"]
        and (t["startedAt"] is None or abs(row["startedAt"] - t["startedAt"]) < 0.01)
        and (t["turnId"] is None or row["turnId"] == t["turnId"])))
    ok &= match
    print(f"{t['sessionId'][:8]:10} {t['pid']:>6} {t['status'] or '-':8} {str(t['alive']):5} {str(t['counted']):5} "
          f"{t['startedAt'] or '-':>15} {row['startedAt'] if row else '-':>15} {t['turnId'] or '-'}"
          f"{'' if t['ended'] is None else (' ended, agents=%d' % t['agents'] if t['ended'] else ' open')}"
          f"  {'OK' if match else 'MISMATCH'}")
for extra in rows: ok = False; print("snapshot has unknown Claude row", extra)
if snap is not None:
    print("一致" if ok else "不一致"); sys.exit(0 if ok else 1)
