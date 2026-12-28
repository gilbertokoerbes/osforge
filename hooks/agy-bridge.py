#!/usr/bin/env python3
"""
agy-bridge.py — runs the OSForge hooks under the Antigravity CLI (agy).

    python3 ./hooks/agy-bridge.py <SessionStart|PreToolUse|PostToolUse|PreInvocation|Stop>

The hooks in this directory speak the Claude Code contract. This bridge converts the agy
payload to that contract, runs the SAME hook scripts as subprocesses, and converts their
answer back. It holds no policy of its own, except for how a destructive command is confirmed.

Contract differences that shape this file (agy 1.6, built-in docs `hooks.md`):
  * stdout is parsed strictly: an unknown key discards the whole answer. Only documented keys
    are ever printed.
  * `"decision": "allow"` means "run it without asking". A hook with no objection must
    therefore print NOTHING, or it would switch off agy's own permission prompt.
  * PostToolUse cannot talk to the model. Its messages are queued on disk and delivered by the
    next PreInvocation, once.
  * There is no UserPromptSubmit. In Claude Code the user's "ok" opens GateGuard for one turn.
    agy only offers `lastUserInput`, which is repeated on every model call, may survive a
    Stop-hook continuation, and in a subagent may be text written by another agent. Reading
    consent from it could let the agent authorise itself, so it is never used. The first attempt
    is denied (state the facts); the retry becomes `force_ask`, and the user confirms the exact
    command in agy's own prompt. "gateguard: sessão liberada" has no equivalent here.

Not run here, because they parse the Claude Code transcript and agy's format is undocumented:
session-save, route-guard, context-threshold. See docs/AGY.md.

Always exits 0. A malformed payload or a crash means "no opinion" (fail open), except that a
destructive command whose gate could not run still asks the user. Stdlib only.
Debug log: OSFORGE_HOOK_DEBUG=1 → ~/.osforge/logs/agy-bridge.log (event names, never payloads).
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import time

sys.dont_write_bytecode = True     # keep __pycache__ out of the plugin directory
HERE = os.path.dirname(os.path.abspath(__file__))
MAX_STDIN = 4 * 1024 * 1024
MAX_NOTICE = 1000
NOTICE_TTL_S = 24 * 3600

SHELL_TOOLS = {"run_command"}
WRITE_TOOLS = {"write_to_file", "write_file", "create_file"}
EDIT_TOOLS = {"replace_file_content", "multi_replace_file_content", "edit_file"}
READ_TOOLS = {"view_file", "read_file"}
# Argument names changed between agy versions; the first one present wins.
PATH_ARGS = ("TargetFile", "AbsolutePath", "Path", "FilePath", "file_path", "path")
COMMAND_ARGS = ("CommandLine", "command_line", "Command", "command")

AGY_HINT = (
    "\n\nApresente os fatos e execute O MESMO comando de novo: o Antigravity vai pedir a "
    "confirmação do usuário. Não reformule nem divida o comando para contornar o gate."
)


def _debug(msg):
    if os.environ.get("OSFORGE_HOOK_DEBUG") != "1":
        return
    try:
        d = os.environ.get("OSFORGE_LOG_DIR") or os.path.expanduser("~/.osforge/logs")
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "agy-bridge.log"), "a", encoding="utf-8") as f:
            f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {msg}\n")
    except OSError:
        pass


# ── agy payload → Claude Code payload ────────────────────────────────────────

def _first_str(d, names):
    for n in names:
        v = d.get(n)
        if isinstance(v, str) and v:
            return v
    return ""


def workdir(p):
    cands = [p.get("cwd")]
    ws = p.get("workspacePaths")
    if isinstance(ws, list):
        cands += ws
    for c in cands:
        if isinstance(c, str) and c.startswith("file://"):
            c = c[len("file://"):]
        if isinstance(c, str) and os.path.isdir(c):
            return c
    return os.path.expanduser("~")


def claude_payload(event, p):
    out = {"hook_event_name": event, "session_id": str(p.get("conversationId") or ""), "cwd": workdir(p)}
    if event == "Stop":
        out["stop_hook_active"] = p.get("continuationActive") is True
    call = p.get("toolCall")
    if isinstance(call, dict):
        name = str(call.get("name") or "")
        args = call.get("args") if isinstance(call.get("args"), dict) else {}
        if name in SHELL_TOOLS:
            out["tool_name"], out["tool_input"] = "Bash", {"command": _first_str(args, COMMAND_ARGS)}
            run_in = _first_str(args, ("Cwd", "cwd"))
            if os.path.isabs(run_in) and os.path.isdir(run_in):
                out["cwd"] = run_in
        elif name in WRITE_TOOLS | EDIT_TOOLS | READ_TOOLS:
            out["tool_name"] = ("Write" if name in WRITE_TOOLS else "Edit" if name in EDIT_TOOLS else "Read")
            out["tool_input"] = {"file_path": _first_str(args, PATH_ARGS)}
    return out


def run_hook(script, payload, timeout, env=None):
    """Run a sibling hook. Returns (ran_ok, text, parsed-or-None)."""
    path = os.path.join(HERE, script)
    if not os.path.isfile(path):
        _debug(f"{script}: missing")
        return False, "", None
    cwd = payload["cwd"]
    full = dict(os.environ, PWD=cwd)          # project_id.py resolves the project from PWD
    for k in ("CLAUDE_SESSION_ID", "CLAUDE_PROJECT_DIR", "CLAUDE_TRANSCRIPT_PATH"):
        full.pop(k, None)                     # agy may have been started from a Claude session
    full.update(env or {})
    argv = [sys.executable or "python3", path] if script.endswith(".py") else ["bash", path]
    try:
        r = subprocess.run(argv, input=json.dumps(payload), capture_output=True, text=True,
                           timeout=timeout, cwd=cwd, env=full, check=False)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        _debug(f"{script}: {type(exc).__name__}")
        return False, "", None
    text = r.stdout.strip()
    try:
        data = json.loads(text) if text else None
    except ValueError:
        data = None
    return r.returncode == 0, text, data if isinstance(data, dict) else None


def _specific(data):
    hso = (data or {}).get("hookSpecificOutput")
    return hso if isinstance(hso, dict) else {}


def emit(obj):
    print(json.dumps(obj, ensure_ascii=False), flush=True)


def _inject(texts):
    return {"injectSteps": [{"systemMessage": {"systemMessage": t}} for t in texts]}


# ── queued notices (PostToolUse → next PreInvocation) ────────────────────────

def _state_dir():
    return os.environ.get("OSFORGE_AGY_STATE_DIR") or os.path.expanduser("~/.osforge/agy")


def _notice_file(p):
    conv = p.get("conversationId")
    if not isinstance(conv, str) or not conv.strip():
        return None
    return os.path.join(_state_dir(), hashlib.sha256(conv.encode("utf-8")).hexdigest()[:32] + ".notices")


def queue_notice(p, text):
    path = _notice_file(p)
    if not path or not text:
        return
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as f:
            f.write(json.dumps(text[:MAX_NOTICE]) + "\n")     # one short append: safe in parallel
    except OSError as exc:
        _debug(f"notice not queued: {type(exc).__name__}")


def take_notices(p):
    path = _notice_file(p)
    if not path or not os.path.exists(path):
        return []
    mine = f"{path}.{os.getpid()}"
    try:
        os.replace(path, mine)                                # atomic claim: delivered once
        with open(mine, encoding="utf-8") as f:
            lines = f.read().splitlines()
        os.unlink(mine)
    except OSError:
        return []
    out = []
    for line in lines:
        try:
            t = json.loads(line)
        except ValueError:
            continue
        if isinstance(t, str) and t not in out:
            out.append(t)
    return out


def prune_notices():
    try:
        for n in os.listdir(_state_dir()):
            f = os.path.join(_state_dir(), n)
            if ".notices" in n and time.time() - os.path.getmtime(f) > NOTICE_TTL_S:
                os.unlink(f)
    except OSError:
        pass


# ── events ───────────────────────────────────────────────────────────────────

def _gate_off():
    return os.environ.get("OSFORGE_GATEGUARD", "").strip().lower() in ("off", "0", "false", "disabled", "disable")


def _load_gateguard():
    sys.path.insert(0, HERE)
    try:
        import gateguard
        return gateguard
    except Exception as exc:
        _debug(f"gateguard not importable: {type(exc).__name__}")
        return None
    finally:
        sys.path.remove(HERE)


def pre_tool_use(p):
    c = claude_payload("PreToolUse", p)
    command = (c.get("tool_input") or {}).get("command")
    if c.get("tool_name") != "Bash" or not command:
        return None
    _, _, scan = run_hook("scan-secrets.py", c, 12)
    if _specific(scan).get("permissionDecision") == "deny":
        return {"decision": "deny", "reason": str(_specific(scan).get("permissionDecisionReason") or "[scan-secrets]")}
    if _gate_off():
        return None

    gg = _load_gateguard()
    ok, _, gate = run_hook("gateguard.py", c, 8)
    if _specific(gate).get("permissionDecision") == "deny":
        reason = str(_specific(gate).get("permissionDecisionReason") or "[GateGuard]")
        # The original hint tells the agent to collect an "ok" in chat, which opens nothing here.
        hint = getattr(gg, "_GRANT_HINT", None)
        reason = reason.replace(hint, "") if hint else reason
        return {"decision": "deny", "reason": reason + AGY_HINT}

    destructive = not ok
    if gg is not None:
        try:
            destructive = bool(gg.is_destructive_bash(command))
        except Exception:
            destructive = True                                # same fail-closed rule as the gate
    if destructive:
        return {"decision": "force_ask",
                "reason": "[GateGuard] Comando destrutivo: confirme se é isto mesmo que deve ser executado. "
                          "(desligar: OSFORGE_GATEGUARD=off)"}
    return None


def post_tool_use(p):
    c = claude_payload("PostToolUse", p)
    if not c.get("tool_name"):
        return {}
    if c["tool_name"] in ("Write", "Edit") and not p.get("error"):
        _, _, data = run_hook("protect-tests.sh", c, 6)
        ctx = _specific(data).get("additionalContext")
        if isinstance(ctx, str):
            queue_notice(p, ctx)
    if os.environ.get("OSFORGE_OBSERVE_CAPTURE", "1") != "0":
        run_hook("observe-capture.py", c, 10)
    return {}


def pre_invocation(p):
    notices = take_notices(p)
    return _inject(notices) if notices else {}


def session_start(p):
    prune_notices()
    c = claude_payload("SessionStart", p)
    c["source"] = "startup"
    texts = []
    _, text, _ = run_hook("canvas-autostart.sh", c, 8)
    if text:
        texts.append(text)
    _, _, data = run_hook("session-resume.sh", c, 18)
    ctx = _specific(data).get("additionalContext")
    if isinstance(ctx, str) and ctx:
        texts.append(ctx)
    return _inject(texts) if texts else {}


def stop(p):
    # Only a turn that ended normally: never reopen one the user cancelled or that failed.
    if p.get("continuationActive") is True or p.get("error"):
        return {}
    if re.search(r"CANCEL|ERROR", str(p.get("terminationReason") or ""), re.I):
        return {}
    _, _, data = run_hook("canvas-feedback.py", claude_payload("Stop", p), 6)
    if (data or {}).get("decision") == "block" and data.get("reason"):
        return {"decision": "continue", "reason": str(data["reason"])}
    return {}


EVENTS = {"PreToolUse": pre_tool_use, "PostToolUse": post_tool_use, "PreInvocation": pre_invocation,
          "SessionStart": session_start, "Stop": stop}


def main():
    event = sys.argv[1] if len(sys.argv) > 1 else ""
    handler = EVENTS.get(event)
    if handler is None:
        return
    try:
        p = json.loads(sys.stdin.read(MAX_STDIN) or "{}")
    except (ValueError, OSError):
        p = None
    if not isinstance(p, dict):
        _debug(f"{event}: payload is not an object")
        p = {}
    try:
        out = handler(p)
    except Exception as exc:                                  # never break the session
        _debug(f"{event}: {type(exc).__name__}")
        out = None if event == "PreToolUse" else {}
    if out is not None:
        emit(out)


if __name__ == "__main__":
    main()
    sys.exit(0)
