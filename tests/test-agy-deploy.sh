#!/usr/bin/env bash
# =============================================================================
# test-agy-deploy.sh — the Antigravity target of deploy.sh, in a temporary HOME
# =============================================================================
# Runs the real deploy.sh. Checks that the plugin installs through the stateful path (ADR-015),
# that each target leaves the other alone, and that nothing of the user's under ~/.gemini or in
# settings.json changes. With `agy` in the PATH it also runs `agy plugin validate --strict`
# (local and read-only: no login, no model). Usage: ./tests/test-agy-deploy.sh
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export OSFORGE_SKIP_PREFLIGHT_TESTS=1
PASS=0; FAIL=0
check() { if eval "$2"; then PASS=$((PASS+1)); echo "  ok   $1"; else FAIL=$((FAIL+1)); echo "  FAIL $1"; fi; }
R="$WORK/repo"; cp -R "$REPO" "$R"
deploy() { local h="$1"; shift; OUT="$(HOME="$h" "$R/deploy.sh" --force-branch --no-archify --no-qdrant --no-brain "$@" 2>&1)"; RC=$?; }
sums() { (cd "$1" && find . -type f -not -path '*/__pycache__/*' | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done); }

H="$WORK/home"; P="$H/.gemini/config/plugins/osforge"
mkdir -p "$H/.gemini/config/plugins/mine" "$H/.claude"
echo '{"plugins":{"mine":true}}' > "$H/.gemini/config/config.json"
echo '{"name":"mine"}' > "$H/.gemini/config/plugins/mine/plugin.json"
echo '# my own rules' > "$H/.gemini/GEMINI.md"
echo '{"theme":"dark"}' > "$H/.claude/settings.json"
MINE="$(sums "$H/.gemini")"

echo "[1] --agy-only"
deploy "$H" --agy-only --dry-run
check "dry-run exits 0 and writes nothing" '[ $RC -eq 0 ] && [ ! -e "$P" ] && [ ! -e "$H/.osforge" ]'
deploy "$H" --agy-only
check "exits 0" '[ $RC -eq 0 ] || { echo "$OUT" | tail -20; false; }'
check "plugin installed (manifest, hooks, rules, skills, agents)" '[ -f "$P/plugin.json" ] && [ -f "$P/hooks.json" ] && [ -f "$P/hooks/agy-bridge.py" ] && [ -f "$P/hooks/lib/project_id.py" ] && [ -f "$P/rules/AGENTS.md" ] && [ -f "$P/skills/spec-design/SKILL.md" ] && [ -f "$P/agents/orchestrator.md" ]'
check "plugin version is the repo version" 'grep -q "\"version\": \"$(tr -d "[:space:]" < "$R/VERSION")\"" "$P/plugin.json"'
check "manifest points at this clone and the first path exists" 'grep -q "$R/skills" "$P/skills/osforge-manifest/SKILL.md" && [ -d "$R/skills" ]'
check "Claude Code untouched" '[ "$(find "$H/.claude" -type f | wc -l | tr -d " ")" = 1 ] && grep -q dark "$H/.claude/settings.json" && [ ! -e "$H/.claude.json" ]'
check "your config.json, plugins and GEMINI.md untouched" '[ "$(cd "$H/.gemini" && find . -type f -not -path "./config/plugins/osforge/*" | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done)" = "$MINE" ]'
if command -v agy >/dev/null 2>&1; then
  check "agy plugin validate --strict" 'HOME="$H" agy plugin validate "$P" --strict >"$WORK/validate.log" 2>&1 || { cat "$WORK/validate.log"; false; }'
else echo "  skip agy not in PATH: plugin validate not run"; fi

echo "[2] both targets, state"
deploy "$H"
check "full deploy exits 0 and installs Claude Code too" '[ $RC -eq 0 ] && [ -f "$H/.claude/CLAUDE.md" ] && [ -f "$P/plugin.json" ]'
check "claude.ai connectors setting is not written" '! grep -q disableClaudeAiConnectors "$H/.claude/settings.json"'
check "no Cursor directory" '[ ! -e "$H/.cursor" ]'
BEFORE="$(sums "$P")"; deploy "$H"
check "second run changes nothing in the plugin" '[ $RC -eq 0 ] && [ "$(sums "$P")" = "$BEFORE" ]'
HOME="$H" "$R/deploy.sh" --doctor >/dev/null 2>&1; check "--doctor clean" '[ $? -eq 0 ]'
echo "my note" >> "$P/rules/AGENTS.md"
HOME="$H" "$R/deploy.sh" --doctor > "$WORK/doctor.log" 2>&1
check "--doctor reports an edited plugin file" 'grep -q "plugins/osforge/rules/AGENTS.md" "$WORK/doctor.log"'
deploy "$H" --agy-only
check "deploy keeps your edit" 'grep -q "my note" "$P/rules/AGENTS.md"'
deploy "$H" --agy-only --force
check "--force restores it" '! grep -q "my note" "$P/rules/AGENTS.md"'

echo "[3] retired files"
mkdir -p "$P/skills/my-skill"; echo mine > "$P/skills/my-skill/SKILL.md"
rm "$R/commands/spec-measure.md"
deploy "$H" --no-agy
check "--no-agy leaves the plugin alone" '[ $RC -eq 0 ] && [ -f "$P/skills/spec-measure/SKILL.md" ]'
deploy "$H" --agy-only
check "a skill that left the repo is removed; Claude Code and your skill stay" '[ $RC -eq 0 ] && [ ! -e "$P/skills/spec-measure" ] && [ -f "$P/skills/my-skill/SKILL.md" ] && [ -f "$H/.claude/CLAUDE.md" ]'
rm -r "$P/skills/my-skill"

echo "[4] uninstall and flags"
HOME="$H" "$R/deploy.sh" --uninstall >/dev/null 2>&1
check "--uninstall removes the plugin's files" '[ -z "$(find "$P" -type f -not -path "*/__pycache__/*" 2>/dev/null)" ]'
check "and only them" '[ "$(cd "$H/.gemini" && find . -type f -not -path "./config/plugins/osforge/*" | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done)" = "$MINE" ]'
deploy "$WORK/none" --cursor-only
check "--cursor-only is refused with an explanation" '[ $RC -ne 0 ] && grep -q "v5.3.1" <<<"$OUT"'
P2="$WORK/proj"; mkdir -p "$P2"
(cd "$P2" && HOME="$H" OSFORGE_REPO="$R" "$R/scripts/install-skill.sh" --agy webapp-testing) >/dev/null 2>&1
check "install-skill --agy installs into .agents/skills" '[ -f "$P2/.agents/skills/webapp-testing/SKILL.md" ] && [ ! -e "$P2/.claude" ]'

echo ""
if [ "$FAIL" -eq 0 ]; then echo "PASSED: $PASS"; else echo "FAILED: $FAIL of $((PASS+FAIL))"; exit 1; fi
