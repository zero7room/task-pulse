#!/bin/bash
# End-to-end check of the LAN service in the running build/TaskPulse.app:
# Bonjour advertising, info, refusal without token, pairing, snapshot over the Mac's LAN address, event stream.
# Pairs one "lan-e2e" token with the real app (kept until the pairing code is reset in the panel).
set -euo pipefail
cd "$(dirname "$0")/.."
port=${TASKPULSE_LAN_PORT:-47821}
ip=$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || echo 127.0.0.1)
base="http://$ip:$port"
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; exit 1; }

browse=$(mktemp)
# dns-sd buffers its output when not on a terminal; give it a pty so the lines land before we stop it.
(script -q /dev/null dns-sd -B _taskpulse._tcp local. >"$browse" 2>&1 & pid=$!; sleep 3; kill "$pid"; wait "$pid") 2>/dev/null || true
grep -q "Add .*_taskpulse._tcp\." "$browse" && pass "dns-sd -B 发现实例：$(grep 'Add .*_taskpulse._tcp\.' "$browse" | head -1 | tr -d '\r' | sed -E 's/.*_taskpulse\._tcp\. +//')" \
  || fail "dns-sd 没有发现 _taskpulse._tcp"
rm -f "$browse"

info=$(curl -sS --max-time 3 "$base/v1/info") || fail "连不上 $base"
pass "GET $base/v1/info → $info"

code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$base/v1/snapshot")
[ "$code" = 401 ] && pass "无 token 取快照 → 401" || fail "无 token 取快照得 $code"

pairing=$(defaults read local.taskpulse lanPairingCode)
token=$(curl -sS --max-time 3 -X POST -H 'Content-Type: application/json' \
  --data "{\"code\":\"$pairing\",\"device\":\"lan-e2e\"}" "$base/v1/pair" | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])') \
  || fail "配对失败"
pass "POST /v1/pair 换得 token（${#token} 字符）"

snapshot=$(curl -sS --max-time 3 -H "Authorization: Bearer $token" "$base/v1/snapshot")
local_count=$(.build/release/TaskPulse --snapshot 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["count"])' || echo "?")
python3 - "$snapshot" "$HOME" "$local_count" <<'EOF'
import json, sys
body, home, local = sys.argv[1], sys.argv[2], sys.argv[3]
s = json.loads(body)
for key in ["count", "tasks", "sessionsReadable", "serverTime", "waitingCount", "macName"]:
    assert key in s, key
for t in s["tasks"]:
    for key in ["title", "source", "hosting", "cwd", "activity", "waiting", "startedAt", "lastEventAt", "agent", "orphanReasons"]:
        assert key in t, key
    assert "/" not in t["cwd"], t["cwd"]
    assert "pid" not in t and "controls" not in t
assert home not in body, "完整家目录路径泄露"
print(f"PASS GET /v1/snapshot：count={s['count']}，waiting={s['waitingCount']}，本机 --snapshot count={local}")
for t in s["tasks"]:
    print(f"     {t['agent']:6} {t['cwd']:20} {'等你确认' if t['waiting'] else '运行中'}  {t['title'][:30]}")
print("PASS 字段齐全，cwd 只有目录名，无家目录路径、pid、controls")
EOF

events=$(curl -sS -N --max-time 3 -H "Authorization: Bearer $token" "$base/v1/stream" 2>/dev/null || true)
echo "$events" | grep -q '^event: snapshot' && pass "GET /v1/stream 立即推送 event: snapshot" || fail "事件流没有推送快照"
