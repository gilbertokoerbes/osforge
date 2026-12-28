#!/usr/bin/env python3
"""
build-agy-plugin.py — renders the OSForge plugin for the Antigravity CLI (agy).

    python3 scripts/build-agy-plugin.py --out DIR [--skills-root PATH]   # build into an empty DIR
    python3 scripts/build-agy-plugin.py --check                          # build in a temp dir, verify

Sources stay single: skills/, commands/, agents/, hooks/ and the manifest in claude-code/SKILLS.md
are converted here; only what has no Claude counterpart lives in agy/. deploy.sh builds into its
staging directory and installs the result with the stateful path (ADR-015).

Conversions (formats from agy's built-in `plugin` and `migrate-agent-settings` guides):
  skills    core allowlist, flattened to skills/<name>/; frontmatter reduced to name+description
  commands  spec-*.md become skills (plugin workflows are deprecated in agy)
  agents    agents/<name>.md with `tools` in agy names; model/color dropped
  manifest  skill `osforge-manifest`, split so that no part exceeds the size limit
  paths     ~/.claude/<x> → the plugin directory

Every limit below is checked on each build, so a file that agy would truncate fails the deploy.
Stdlib only; output is deterministic.
"""
import argparse
import json
import os
import re
import shutil
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
sys.dont_write_bytecode = True
from _extract_index import extract_frontmatter  # noqa: E402

PLUGIN_DIR = "~/.gemini/config/plugins/osforge"
RULE_MAX_BYTES = 24000          # agy truncates a rule file above this
RULES_MAX_TOKENS = 20000        # agy demotes always-on rules above this budget
SKILL_MAX_BYTES = 24000         # only this much of a SKILL.md body is loaded
PART_MAX_BYTES = 20000          # manifest parts: read in one go, never cut

# Core skills that only make sense in Claude Code.
SKIP_SKILLS = {"smart-model-dispatch"}      # Claude model IDs and the Agent tool's `model:`
HOOKS = ["agy-bridge.py", "scan-secrets.py", "gateguard.py", "session-resume.sh", "observe-capture.py",
         "protect-tests.sh", "canvas-autostart.sh", "canvas-feedback.py",
         "lib/project_id.py", "lib/scrub.py"]
DOCS = ["PLAN.template.md", "SKILL.template.md", "SKILL-STANDARD.md"]

ALL_TOOLS = ["read_file", "edit_file", "write_file", "run_command", "manage_task", "search_web"]
TOOL_MAP = {
    "Read": ["read_file"], "Glob": ["read_file"], "Grep": ["read_file"],
    "Edit": ["edit_file"], "MultiEdit": ["edit_file"], "Write": ["write_file"],
    "Bash": ["run_command", "manage_task"], "WebSearch": ["search_web"], "WebFetch": ["search_web"],
}
BUILTIN_AGENTS = {"self", "browser", "research"}

PATHS = [(re.compile(r"(?:~|\$HOME|\$\{HOME\})/\.claude/" + src), PLUGIN_DIR + dst) for src, dst in [
    (r"skills\b", "/skills"), (r"orchestrator\b", "/orchestrator"), (r"canvas\b", "/canvas"),
    (r"docs\b", "/docs"), (r"hooks\b", "/hooks"), (r"agents\b", "/agents"),
    (r"CONTEXT\.md", "/rules/CONTEXT.md"), (r"SKILLS\.md", "/skills/osforge-manifest/SKILL.md"),
    (r"CLAUDE\.md", "/rules/AGENTS.md"),
]]


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read()


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def split_frontmatter(text):
    m = re.match(r"\A---[ \t]*\r?\n(.*?)\r?\n---[ \t]*\r?\n?", text, re.S)
    return (m.group(1), text[m.end():]) if m else ("", text)


def repath(text):
    for rx, dst in PATHS:
        text = rx.sub(dst, text)
    return text


def frontmatter(**fields):
    """JSON strings and lists are valid YAML flow scalars, so quotes and colons are safe."""
    lines = [f"{k}: {json.dumps(v, ensure_ascii=False)}" for k, v in fields.items() if v is not None]
    return "---\n" + "\n".join(lines) + "\n---\n"


def fit_body(skill_dir, body):
    """Move the last sections of an oversized SKILL.md body to references/, with a pointer up front."""
    if len(body.encode()) <= SKILL_MAX_BYTES:
        return body
    note = ("\n> **Continues in [`references/continued.md`](references/continued.md).** "
            "Read that file too: it holds the last sections of this skill.\n")
    cuts = [m.start() for m in re.finditer(r"(?m)^## ", body)
            if len((body[:m.start()] + note).encode()) <= SKILL_MAX_BYTES]
    if not cuts or cuts[-1] == 0:
        raise SystemExit(f"❌ agy: cannot split {skill_dir}/SKILL.md under {SKILL_MAX_BYTES} bytes")
    write(os.path.join(skill_dir, "references", "continued.md"), body[cuts[-1]:])
    return note + body[:cuts[-1]]


def core_skills():
    return [s.strip() for s in read("claude-code", "skills-core.txt").splitlines()
            if s.strip() and not s.lstrip().startswith("#")]


def build_skills(out):
    for rel in core_skills():
        name = os.path.basename(rel)
        if name in SKIP_SKILLS:
            continue
        dst = os.path.join(out, "skills", name)
        if os.path.exists(dst):
            raise SystemExit(f"❌ agy: two core skills named '{name}'")
        shutil.copytree(os.path.join(ROOT, "skills", rel), dst,
                        ignore=shutil.ignore_patterns("__pycache__", "*.pyc", ".DS_Store"))
        for base, _, files in os.walk(dst):
            for f in files:
                if f.endswith(".md"):
                    p = os.path.join(base, f)
                    with open(p, encoding="utf-8") as fh:
                        src = fh.read()
                    text = repath(src)
                    if base == dst and f == "SKILL.md":
                        _, body = split_frontmatter(text)
                        text = frontmatter(name=name, description=extract_frontmatter(text)[1]) + fit_body(dst, body)
                    if text != src:
                        write(p, text)


def build_commands(out):
    for f in sorted(os.listdir(os.path.join(ROOT, "commands"))):
        if not (f.startswith("spec-") and f.endswith(".md")):
            continue                                # supabase-mcp.md edits Claude's .mcp.json
        name = f[:-3]
        text = repath(read("commands", f))
        body = split_frontmatter(text)[1].lstrip("\n")
        body = re.sub(r"\$(?:ARGUMENTS|[1-9])\b", "what the user asked for", body)
        write(os.path.join(out, "skills", name, "SKILL.md"),
              frontmatter(name=name, description=extract_frontmatter(text)[1])
              + f"\n# {name}\n\nApply this to what the user asked for.\n\n" + body)


def agent_tools(fm):
    m = re.search(r"^tools:[ \t]*(.+)$", fm, re.M)
    if not m:
        return ALL_TOOLS
    out = []
    for t in re.split(r"[,\s]+", m.group(1).strip("[] ")):
        for mapped in TOOL_MAP.get(t.strip("\"'"), []):
            if mapped not in out:
                out.append(mapped)
    return out


def build_agents(out):
    sources = [(f[:-3], ("agents", f)) for f in sorted(os.listdir(os.path.join(ROOT, "agents"))) if f.endswith(".md")]
    sources.append(("orchestrator", ("agents", "orchestrator", "AGENT.md")))
    for name, src in sources:
        text = repath(read(*src))
        fm, body = split_frontmatter(text)
        if name in BUILTIN_AGENTS:
            name = "osforge-" + name
        skills = re.search(r"^skills:[ \t]*(.+)$", fm, re.M)
        if skills:
            body = body.rstrip("\n") + f"\n\n## Skills\n\nRead the ones that match the task: {skills.group(1).strip()}.\n"
        tools = agent_tools(fm)
        if name == "orchestrator":
            tools = tools + ["invoke_subagent"]
        head = frontmatter(name=name, description=extract_frontmatter(text)[1])
        head = head[:-4] + f"subagent: true\nmainAgent: false\ntools: [{', '.join(tools)}]\n---\n"
        write(os.path.join(out, "agents", name + ".md"), head + body)
    support = os.path.join(ROOT, "agents", "orchestrator")
    for base, _, files in os.walk(support):
        for f in sorted(files):
            p = os.path.join(base, f)
            rel = os.path.relpath(p, support)
            if rel != "AGENT.md":
                write(os.path.join(out, "orchestrator", rel), repath(read(os.path.relpath(p, ROOT))))


def manifest_block():
    m = re.search(r"<!-- MANIFEST:START.*?-->\n(.*?)<!-- MANIFEST:END -->", read("claude-code", "SKILLS.md"), re.S)
    if not m:
        raise SystemExit("❌ agy: MANIFEST block not found in claude-code/SKILLS.md")
    return m.group(1)


def build_manifest(out, skills_root):
    sections = re.split(r"(?m)^(?=## )", manifest_block())[1:]      # [0] = Claude-specific preamble
    parts, cur = [], ""
    for sec in sections:
        chunks = [sec]
        if len(sec.encode()) > PART_MAX_BYTES:                       # one huge group: split by line
            title = sec.split("\n", 1)[0]
            chunks, buf = [], ""
            for line in sec.splitlines(True):
                if len((buf + line).encode()) > PART_MAX_BYTES:
                    chunks.append(buf)
                    buf = title + " (continued)\n\n"
                buf += line
            chunks.append(buf)
        for c in chunks:
            if cur and len((cur + c).encode()) > PART_MAX_BYTES:
                parts.append(cur)
                cur = ""
            cur += c
    parts.append(cur)
    base = os.path.join(out, "skills", "osforge-manifest")
    listing = []
    for i, text in enumerate(parts, 1):
        name = f"references/manifest-{i}.md"
        write(os.path.join(base, name), text.replace("__OSFORGE_SKILLS_ROOT__", skills_root))
        groups = "; ".join(t.strip() for t in re.findall(r"(?m)^## (.+)$", text))
        listing.append(f"- [`{name}`]({name}): {groups}")
    body = read("agy", "skills", "osforge-manifest", "SKILL.md")
    write(os.path.join(base, "SKILL.md"), body.replace("__OSFORGE_SKILLS_ROOT__", skills_root)
          .replace("__OSFORGE_MANIFEST_PARTS__", "\n".join(listing)))


def build(out, skills_root):
    if os.path.isdir(out) and os.listdir(out):
        raise SystemExit(f"❌ agy: output directory is not empty: {out}")
    plugin = json.loads(read("agy", "plugin.json"))
    plugin["version"] = read("VERSION").strip()
    write(os.path.join(out, "plugin.json"), json.dumps(plugin, indent=2, ensure_ascii=False) + "\n")
    for f in ("hooks.json", "mcp_config.json", "README.md"):
        write(os.path.join(out, f), read("agy", f))
    for f in sorted(os.listdir(os.path.join(ROOT, "agy", "rules"))):
        write(os.path.join(out, "rules", f), read("agy", "rules", f))
    write(os.path.join(out, "rules", "CONTEXT.md"),
          frontmatter(trigger="always_on") + repath(read("claude-code", "CONTEXT.md")))
    build_skills(out)
    build_commands(out)
    build_agents(out)
    build_manifest(out, skills_root)
    for f in HOOKS:
        write(os.path.join(out, "hooks", f), read("hooks", f))
    for f in ("server.ts", "viewer.html"):
        write(os.path.join(out, "canvas", f), read("scripts", "canvas", f))
    for f in DOCS:
        write(os.path.join(out, "docs", f), repath(read("docs", f)))


def verify(out, skills_root):
    """What agy would silently truncate, skip or reject. Returns a list of problems."""
    bad = []

    def rd(p):
        with open(p, encoding="utf-8") as f:
            return f.read()

    always = 0
    for f in sorted(os.listdir(os.path.join(out, "rules"))):
        text = rd(os.path.join(out, "rules", f))
        size = len(text.encode())
        if size > RULE_MAX_BYTES:
            bad.append(f"rules/{f}: {size} bytes, limit {RULE_MAX_BYTES}")
        if "trigger: glob" not in split_frontmatter(text)[0]:
            always += size
    if always / 3 > RULES_MAX_TOKENS:                                # pessimistic: 3 bytes per token
        bad.append(f"always-on rules: ~{always // 3} tokens, budget {RULES_MAX_TOKENS}")

    skills = sorted(os.listdir(os.path.join(out, "skills")))
    for s in skills:
        text = rd(os.path.join(out, "skills", s, "SKILL.md"))
        name, desc = extract_frontmatter(text)
        if len(split_frontmatter(text)[1].encode()) > SKILL_MAX_BYTES:
            bad.append(f"skills/{s}: body over {SKILL_MAX_BYTES} bytes")
        if name != s:
            bad.append(f"skills/{s}: name is '{name}'")
        if not desc:
            bad.append(f"skills/{s}: empty description")
    agents = sorted(os.listdir(os.path.join(out, "agents")))
    for a in agents:
        name, desc = extract_frontmatter(rd(os.path.join(out, "agents", a)))
        if name != a[:-3] or not desc:
            bad.append(f"agents/{a}: name '{name}' or empty description")

    refs = os.path.join(out, "skills", "osforge-manifest", "references")
    index = ""
    for f in sorted(os.listdir(refs)):
        text = rd(os.path.join(refs, f))
        index += text
        if len(text.encode()) > RULE_MAX_BYTES:
            bad.append(f"osforge-manifest/{f}: {len(text.encode())} bytes")
    want = [ln for ln in manifest_block().splitlines() if ln.startswith("- ")]
    missing = [ln for ln in want if ln.replace("__OSFORGE_SKILLS_ROOT__", skills_root) not in index]
    if missing:
        bad.append(f"manifest: {len(missing)} of {len(want)} entries missing")

    for cmd in re.findall(r"\./(hooks/[\w./-]+)", rd(os.path.join(out, "hooks.json"))):
        if not os.path.isfile(os.path.join(out, cmd)):
            bad.append(f"hooks.json: {cmd} is not in the plugin")
    for base, _, files in os.walk(out):
        for f in files:
            if f.endswith((".md", ".json")):
                text = rd(os.path.join(base, f))
                rel = os.path.relpath(os.path.join(base, f), out)
                if "__OSFORGE_" in text:
                    bad.append(f"{rel}: unexpanded token")
                if re.search(r"~/\.claude/(skills|orchestrator|canvas|docs|CONTEXT)", text):
                    bad.append(f"{rel}: points into ~/.claude")
    return bad, f"skills={len(skills)} agents={len(agents)} manifest={len(want)} always-on≈{always // 3} tokens"


def main():
    ap = argparse.ArgumentParser(description="Build the OSForge plugin for Antigravity")
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--out")
    g.add_argument("--check", action="store_true")
    ap.add_argument("--skills-root", default=os.path.join(ROOT, "skills"))
    a = ap.parse_args()
    out = a.out or tempfile.mkdtemp(prefix="osforge-agy-")
    try:
        build(out, a.skills_root)
        bad, summary = verify(out, a.skills_root)
    finally:
        if a.check:
            shutil.rmtree(out, ignore_errors=True)
    for b in bad:
        print(f"  ❌ agy plugin: {b}")
    print(f"agy plugin: {summary} → {len(bad)} problem(s)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
