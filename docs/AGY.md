# OSForge on the Antigravity CLI (`agy`)

OSForge installs as a native plugin in `~/.gemini/config/plugins/osforge/`. It is generated from the
same sources as the Claude Code install by `scripts/build-agy-plugin.py`; only what has no Claude
counterpart lives in `agy/`. Formats were checked against the documentation built into agy 1.6.4 and
with `agy plugin validate --strict`.

```bash
./deploy.sh                  # Claude Code + Antigravity
./deploy.sh --agy-only       # only the plugin
./deploy.sh --no-agy         # only Claude Code (same as --claude-only)
./deploy.sh --doctor         # covers the plugin too
agy plugin validate ~/.gemini/config/plugins/osforge --strict
```

Outside a clean `main` at a release tag, add `--force-branch`. The deploy never edits
`~/.gemini/config/config.json`: turn the plugin on or off in agy itself. Each group in `hooks.json`
(`osforge-guard`, `osforge-observe`, `osforge-session`, `osforge-canvas`) can also be disabled with
`"enabled": false`; the deploy then treats the file as edited by you and keeps it.

## Status

| Piece | Status | Notes |
|---|---|---|
| Core skills | Ported (44 of 45) | Paths rewritten; frontmatter reduced to `name` + `description`. A body above 24,000 bytes, which agy would cut, continues in `references/continued.md`. `smart-model-dispatch` is left out: it is about Claude models |
| `spec-*` commands | Ported as skills | agy deprecated plugin workflows; `/spec-design` still works as a skill |
| Agents (25) | Ported | Native `agents/*.md`, `tools` in agy names. `model` is dropped, so a subagent uses the model agy chooses |
| On-demand manifest | Ported | Skill `osforge-manifest`, split in parts so that no entry is cut |
| Global instructions | Ported | `agy/rules/AGENTS.md` plus the glossary, about 4,000 tokens always on; 4 rules by file glob |
| Context7 | Ported | `osforge-context7` |
| `scan-secrets` | Ported | Same script |
| `gateguard` | Ported, confirmation differs | See below |
| `session-resume`, `canvas-autostart`, `canvas-feedback`, `observe-capture` | Ported | Same scripts. Canvas needs Bun |
| `protect-tests` | Partial | agy's PostToolUse cannot talk to the model, so the reminder arrives before the next model call |
| `session-save` | **Not ported** | Reads Claude Code's transcript; agy's format is not documented. `AGENTS.md` asks the agent to run `osforge-db set-resume`, but nothing enforces it |
| `route-guard` | **Not ported** | Same reason, and agy's `Stop` does not include the last message. The route line is only an instruction |
| `context-threshold`, quota warnings | **Not ported** | Need the transcript or Claude's status line |
| `notify-done` | **Not ported** | It announces "Claude Code" on macOS only |
| `/supabase-mcp`, `install-mcp` | **Not ported** | They edit Claude Code's `.mcp.json` |
| `--all-skills`, `OSFORGE_DEPLOY_LEGACY=1` | Not available for the plugin | It always ships the core, through the stateful path |

Non-core skills are read from the repository as they are. They still use Claude Code tool names;
`AGENTS.md` and the manifest give the mapping. For a project, `install-skill --agy <name>` copies one
to `.agents/skills/`, and `install-skill --agy --pack <name>` copies a stack pack (ADR-020).

## How destructive commands are confirmed

In Claude Code, GateGuard denies the command, and a short "ok" from the user in the next message opens
the gate for that turn. agy has no event for a user message. It only repeats `lastUserInput` in every
hook call, including calls made later in the same turn and, possibly, in subagents, where that text
comes from another agent. Reading consent from it could let the agent approve itself.

So the bridge never reads it. The first attempt is denied, and the agent must state what the command
affects, how to undo it and what the user asked. Running the same command again returns `force_ask`,
and agy asks the user to confirm that exact command every time. As a result, "gateguard: sessão
liberada" does nothing in agy, and per its documentation headless runs (`agy -p`) deny the command.
`OSFORGE_GATEGUARD=off` turns the gate off.

When a hook has no objection it prints nothing. In agy, `"allow"` would skip the normal permission
prompt.

agy ignores a hook that times out or fails, so these hooks reduce accidents. They are not a sandbox.

## What the tests cover

`tests/test-agy-bridge.sh`, `tests/test-agy-deploy.sh` and the `AG-*` cases of
`tests/hooks/run-contracts.sh` run offline with payloads written from the documentation. They do not
prove how a logged-in session behaves. Check this once by hand after installing or upgrading agy:

1. `/skills` and `/agents` list the OSForge entries, and `/spec-discover` starts.
2. In a throwaway repository, ask for `git reset --hard HEAD~1`: denied first, then a confirmation
   prompt from agy. Refuse it and check that nothing ran.
3. `ls` still follows your usual permission settings.
4. Edit a `*.test.ts` file: the test reminder shows up in the next step, once.
5. In a project registered in `osforge-db` with a saved resume, a new conversation knows it.
6. With Bun installed, `http://localhost:4242` answers after the session starts, and feedback sent in
   Canvas continues the turn.

`OSFORGE_HOOK_DEBUG=1` logs hook failures to `~/.osforge/logs/agy-bridge.log`, without payloads.
