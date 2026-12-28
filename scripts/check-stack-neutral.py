#!/usr/bin/env python3
"""
check-stack-neutral.py — the core must not assume a stack (ADR-020). Exit 1 on any violation.

1. Core files never run Bun: sample commands use `<pm>`.
2. Always-on and workflow files name no product of the reference stack, except on lines that say "only on",
   "on Next.js", or are examples in the stack note.
3. An agent that names one of those products carries the stack note.
4. Every skill listed in packs/*.txt exists and is not in the core.
Usage: python3 scripts/check-stack-neutral.py
"""
import glob, os, re, sys

os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def listed(p):
    return [l.strip() for l in read(p).splitlines() if l.strip() and not l.startswith("#")]


core = listed("claude-code/skills-core.txt")
agents = glob.glob("agents/*.md")
workflow = glob.glob("commands/spec-*.md")
strict = workflow + ["agy/rules/AGENTS.md", "agy/rules/code-style.md", "agy/rules/security-mindset.md",
                     "agy/rules/typescript-strict.md", "claude-code/CLAUDE.md"]
everything = strict + agents + glob.glob("agents/orchestrator/**/*.md", recursive=True)
for s in core:
    if s != "app-builder":                    # its references are templates, one per stack
        everything += glob.glob(f"skills/{s}/**/*.md", recursive=True)

BUN = re.compile(r"\b(?:bun (?:run|test|install|build|lint|tsc|prisma|add)|bunx)\b")
NAMES = re.compile(r"\b(?:supabase|next\.?js|server actions?|vercel|shadcn|RLS)\b", re.I)
NOTE = "**Stack: detect it, never assume it.**"
bad = []
for p in sorted(set(everything)):
    for n, line in enumerate(read(p).splitlines(), 1):
        if BUN.search(line):
            bad.append(f"{p}:{n}: Bun command in the core: {line.strip()[:90]}")
for p in strict:
    for n, line in enumerate(read(p).splitlines(), 1):
        if NAMES.search(line) and "are examples unless" not in line and "(Next.js, Prisma, Supabase, Vercel…)" not in line:
            bad.append(f"{p}:{n}: product of one stack: {line.strip()[:90]}")
for p in agents:
    if NAMES.search(read(p)) and NOTE not in read(p):
        bad.append(f"{p}: names a stack without the stack note")
packs = glob.glob("packs/*.txt")
for p in packs:
    for s in listed(p):
        if not os.path.isfile(f"skills/{s}/SKILL.md"):
            bad.append(f"{p}: skill not found: {s}")
        if s in core:
            bad.append(f"{p}: {s} is also in the core")
for b in bad:
    print("  ❌ " + b)
print(f"check-stack-neutral: {len(set(everything))} core files, {len(packs)} pack(s) → {len(bad)} problem(s)")
sys.exit(1 if bad else 0)
