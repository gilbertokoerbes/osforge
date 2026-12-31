#!/usr/bin/env bash
# =============================================================================
# test-agy-bridge.sh — behaviour of hooks/agy-bridge.py across several calls
# =============================================================================
# run-contracts.sh checks one payload at a time. This covers what only shows up in a sequence or
# with real state: deny → user confirmation, no self-authorisation through `lastUserInput`,
# notices delivered once, resume injection, Canvas feedback, kill-switches, a broken plugin.
# Offline: temporary HOME, fake secrets, no model. Usage: ./tests/test-agy-bridge.sh
# =============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v git >/dev/null || { echo "SKIP: git not found"; exit 0; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"; mkdir -p "$HOME/.local/bin"
for v in $(env | sed -n 's/^\(OSFORGE_[A-Z_]*\)=.*/\1/p') CLAUDE_SESSION_ID CLAUDE_PROJECT_DIR CLAUDE_TRANSCRIPT_PATH; do unset "$v"; done
export OSFORGE_CANVAS_HEALTH_URL="http://127.0.0.1:1/api/health" CANVAS_PORT=1
PLUGIN="$HOME/.gemini/config/plugins/osforge"
python3 "$ROOT/scripts/build-agy-plugin.py" --out "$PLUGIN" >/dev/null || { echo "FAILED: plugin did not build"; exit 1; }
mv "$PLUGIN/canvas/server.ts" "$WORK/server.ts"   # no real Canvas server is ever started here
cp "$ROOT/scripts/osforge-db.py" "$HOME/.local/bin/osforge-db"; chmod +x "$HOME/.local/bin/osforge-db"
cp "$ROOT/scripts/osforge_brain.py" "$HOME/.local/bin/"
REPO="$WORK/shop"; mkdir -p "$REPO"
( cd "$REPO" && git init -q && git config user.email t@example.invalid && git config user.name t && echo x > a.txt && git add a.txt && git commit -qm init )

PLUGIN="$PLUGIN" REPO="$REPO" WORK="$WORK" python3 - <<'PY'
import http.server, json, os, shutil, subprocess, sys, threading
PLUGIN, REPO, WORK = os.environ["PLUGIN"], os.environ["REPO"], os.environ["WORK"]
fails, total = [], 0

def check(name, cond, detail=""):
    global total
    total += 1
    print(f"  {'ok  ' if cond else 'FAIL'} {name}" + (f"   [{detail}]" if detail and not cond else ""))
    if not cond:
        fails.append(name)

def call(event, conv="c1", env=None, plugin=PLUGIN, cwd=REPO, **fields):
    p = {**fields, "conversationId": conv, "workspacePaths": [cwd], "cwd": cwd, "hookEventName": event}
    r = subprocess.run(["sh", "-c", f"python3 ./hooks/agy-bridge.py {event}"], input=json.dumps(p), text=True,
                       capture_output=True, cwd=plugin, timeout=60, env={**os.environ, **(env or {})})
    assert r.returncode == 0, (event, r.returncode, r.stderr[-400:])
    return json.loads(r.stdout) if r.stdout.strip() else None

def shell(cmd, **k):
    return call("PreToolUse", toolCall={"id": "1", "name": "run_command", "args": {"CommandLine": cmd}}, stepIdx=1, **k)

def tool(name, args, **k):
    return call("PostToolUse", toolCall={"id": "1", "name": name, "args": args}, stepIdx=2, **k)

def texts(out):
    return [s["systemMessage"]["systemMessage"] for s in (out or {}).get("injectSteps", [])]

def decision(out):
    return (out or {}).get("decision")

print("[1] destructive commands")
RESET = "git reset --hard HEAD~1"
a = shell(RESET, lastUserInput="limpe o repositório")
check("first attempt is denied", decision(a) == "deny")
check("the reason does not promise that an 'ok' in chat opens the gate", "libera automaticamente" not in a["reason"] and "MESMO comando" in a["reason"])
for word in ("ok", "sim", "pode executar", "gateguard: sessão liberada"):
    for n in (None, 0, 1):
        k = {} if n is None else {"invocationNum": n}
        call("PreInvocation", lastUserInput=word, **k)
check("consent-like lastUserInput never opens the gate for another command",
      decision(shell("git clean -fdx", lastUserInput="pode executar")) == "deny")
b = shell(RESET, lastUserInput="ok")
check("retry of the same command asks the user", decision(b) == "force_ask")
check("and keeps asking every time", decision(shell(RESET)) == "force_ask")
check("another conversation starts from deny", decision(shell(RESET, conv="c2")) == "deny")
check("rm -rf ~ is denied even on retry", [decision(shell("rm -rf ~")) for _ in range(3)] == ["deny"] * 3)
check("forced push is denied first", decision(shell("git push --force origin main")) == "deny")
check("harmless command: no opinion, so agy keeps its own permission prompt", shell("npm test") is None)
check("other tools: no opinion", call("PreToolUse", toolCall={"name": "write_file", "args": {"Path": "x"}}) is None)
check("OSFORGE_GATEGUARD=off", shell("git clean -fdx", conv="c3", env={"OSFORGE_GATEGUARD": "off"}) is None)
check("gate off keeps scan-secrets", decision(shell("rm -rf ~", conv="c3", env={"OSFORGE_GATEGUARD": "off"})) == "deny")

print("[2] staged credentials")
with open(os.path.join(REPO, "cfg.py"), "w") as f:
    f.write("KEY = 'sk-ant-api03-" + "A" * 40 + "'\n")
subprocess.run(["git", "add", "cfg.py"], cwd=REPO, check=True)
s = shell("git commit -m x")
check("commit is denied and names the file", decision(s) == "deny" and "cfg.py" in s["reason"])
s = call("PreToolUse", cwd=WORK, toolCall={"name": "run_command", "args": {"CommandLine": "git commit -m x", "Cwd": REPO}})
check("the command's own Cwd is the one scanned", decision(s) == "deny")
subprocess.run(["git", "reset", "-q"], cwd=REPO, check=True)
check("clean commit: no opinion", shell("git commit -m x") is None)

print("[3] test-file notice")
check("PostToolUse itself says nothing", tool("write_to_file", {"TargetFile": "src/a.test.ts"}) == {})
tool("edit_file", {"Path": "src/a.test.ts"})
tool("edit_file", {"Path": "src/b.spec.ts"}, error="failed")
tool("edit_file", {"Path": "src/app.ts"})
check("not delivered to another conversation", call("PreInvocation", conv="c2") == {})
n = texts(call("PreInvocation", invocationNum=4))
check("delivered once, without duplicates, failed edits or ordinary files", len(n) == 1 and "a.test.ts" in n[0], str(n))
check("not repeated", call("PreInvocation", invocationNum=5) == {})
tool("write_file", {"Path": "src/it's$(touch " + WORK + "/pwned).test.ts"})
call("PreInvocation")
check("a file name is never executed", not os.path.exists(os.path.join(WORK, "pwned")))

print("[4] project memory")
db = lambda *x: subprocess.run([os.path.expanduser("~/.local/bin/osforge-db"), *x], cwd=REPO, text=True, capture_output=True)
check("unregistered project: nothing injected", call("SessionStart") == {})
db("init"); db("upsert-project", "shop", "Shop", "standard", "active", f"--root={REPO}")
r2 = db("set-resume", "shop", "Next: checkout tests")
r = call("SessionStart")
check("registered project: resume injected", any("checkout tests" in t for t in texts(r)), f"{r} {r2.stderr[-200:]}")
os.makedirs(os.path.join(REPO, "src"), exist_ok=True)
check("also from a subdirectory", any("checkout tests" in t for t in texts(call("SessionStart", cwd=os.path.join(REPO, "src")))))
tool("run_command", {"CommandLine": "npm run zebra"})
import sqlite3
con = sqlite3.connect(os.path.expanduser("~/.osforge/osforge.db"))
seen = lambda: str(con.execute("SELECT * FROM observations").fetchall())
check("tool use recorded for the evolve cycle", "zebra" in seen())
tool("run_command", {"CommandLine": "npm run quagga"}, env={"OSFORGE_OBSERVE_CAPTURE": "0"})
check("OSFORGE_OBSERVE_CAPTURE=0", "quagga" not in seen())

print("[5] Canvas feedback")
data = os.path.join(WORK, "canvas"); os.makedirs(data + "/feedback"); os.makedirs(data + "/artifacts")
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(json.dumps({"ok": True, "dir": data}).encode())
    def log_message(self, *a): pass
srv = http.server.HTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
env = {"OSFORGE_CANVAS_HEALTH_URL": f"http://127.0.0.1:{srv.server_port}/api/health"}
with open(data + "/feedback/shop-plan.json", "w") as f:
    json.dump({"revision": 1, "submittedAt": "t", "comment": "troque a fila", "responses": {}}, f)
ok = {"terminationReason": "NO_TOOL_CALL", "fullyIdle": True}
check("a cancelled turn is never reopened", call("Stop", env=env, terminationReason="USER_CANCELED") == {})
check("nor a failed one", call("Stop", env=env, terminationReason="ERROR", error="x") == {})
check("nor one already reopened", call("Stop", env=env, continuationActive=True, **ok) == {})
s = call("Stop", env=env, **ok)
check("pending feedback continues the turn", decision(s) == "continue" and "troque a fila" in s["reason"], str(s))
check("and is delivered once", call("Stop", env=env, **ok) == {})

shutil.copy(WORK + "/server.ts", PLUGIN + "/canvas/server.ts")
os.makedirs(WORK + "/bin")
with open(WORK + "/bin/bun", "w") as f:
    f.write('#!/bin/sh\necho "$1" > "' + WORK + '/bun-args"\n')
os.chmod(WORK + "/bin/bun", 0o755)
call("SessionStart", env={"PATH": WORK + "/bin:" + os.environ["PATH"], "CANVAS_PORT": "59999"})
started = open(WORK + "/bun-args").read().strip() if os.path.exists(WORK + "/bun-args") else ""
check("SessionStart starts the server shipped in the plugin", os.path.realpath(started) == os.path.realpath(PLUGIN + "/canvas/server.ts"), started)

print("[6] broken installation")
broken = os.path.join(WORK, "broken"); shutil.copytree(PLUGIN, broken); os.unlink(broken + "/hooks/gateguard.py")
check("gate missing: a destructive command still asks the user", decision(shell("git clean -fdx", conv="c9", plugin=broken)) == "force_ask")
with open(broken + "/hooks/gateguard.py", "w") as f:
    f.write("raise RuntimeError('x')\n")
check("gate crashing: still asks", decision(shell("git clean -fdx", conv="c9", plugin=broken)) == "force_ask")

print()
if fails:
    print(f"FAILED: {len(fails)} of {total}"); [print("  -", f) for f in fails]; sys.exit(1)
print(f"PASSED: {total}/{total}")
PY
exit $?
