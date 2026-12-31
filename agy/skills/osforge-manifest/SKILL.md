---
name: osforge-manifest
description: "Index of the on-demand OSForge skills that are not installed in this plugin. Use when a capability seems missing, or before producing a multi-step deliverable (review, audit, plan, flow) that a specialised skill may already cover."
---

# OSForge on-demand manifest

The skills indexed here are **not** installed in the plugin, so you cannot see them by
description. The index is generated from the repository and is authoritative.

## Resolution protocol

1. **Lexical**: search the index with `grep_search` for the topic (English keywords) in the
   `references/` folder next to this file, or open the part that matches the group below.
2. **Semantic**: nothing matches but the intent is clear: `osforge-db recall "<4-8 keywords>"`.
3. **Load**: read the skill's `SKILL.md` before starting the work, and follow it. Naming a skill
   without reading it does not apply it.
4. **Promote**: it will be needed again in this project: `install-skill --agy <name>` copies it to
   `.agents/skills/`, where it is native from the next session on.

**Path rule:** `__OSFORGE_SKILLS_ROOT__/<name>/SKILL.md`. Paths that differ are shown in
parentheses in the index. These skills were written for Claude Code: read "Read/Edit/Write/Bash"
as `read_file`/`edit_file`/`write_file`/`run_command`, and "Agent tool" as `invoke_subagent`.

**Heavy skills** (`offensive-*`, `imagegen-*`, `agency/*`): have a subagent read them instead of
loading them into the main conversation.

## Index parts

__OSFORGE_MANIFEST_PARTS__
