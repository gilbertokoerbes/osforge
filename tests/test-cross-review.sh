#!/usr/bin/env bash
# test-cross-review.sh — skills/cross-review with fake `claude` and `agy` on PATH: what leaves the repository, which
# flags block the reviewer, and how failures are reported. Offline. Usage: tests/test-cross-review.sh
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
check(){ if eval "$2"; then PASS=$((PASS+1)); echo "  ✅ $1"; else FAIL=$((FAIL+1)); echo "  ❌ $1"; fi; }
export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1; unset OSFORGE_CROSS_REVIEW
mkdir -p "$HOME" "$WORK/bin" "$WORK/p/src" "$WORK/p/.agents" "$WORK/seen"
for c in claude agy; do cat > "$WORK/bin/$c" <<'F'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$SEEN/args"; pwd -P > "$SEEN/cwd"; rm -rf "$SEEN/copy"; cp -R . "$SEEN/copy"
[ -n "${FAKE_TOUCH:-}" ] && echo x >> "$FAKE_TOUCH"
[ -n "${FAKE_SLEEP:-}" ] && sleep "$FAKE_SLEEP"
printf '%b\n' "${FAKE_OUT-Nothing found.\nVERDICT: APPROVE}"; exit "${FAKE_RC:-0}"
F
chmod +x "$WORK/bin/$c"; done
export PATH="$WORK/bin:$PATH" SEEN="$WORK/seen"
cd "$WORK/p" || exit 1
g(){ git -c user.name=t -c user.email=t@example.invalid "$@"; }
git init -q; git symbolic-ref HEAD refs/heads/main
printf 'ignored.txt\n' > .gitignore; echo 'export const a = 1' > src/a.ts; echo 'TOKEN=x' > .env; echo '{}' > .agents/hooks.json
ln -s "$HOME" link; g add -A -f; g commit -qm one
git checkout -q -b feat; echo 'export const a = 2' > src/a.ts; g commit -qam two
KEY="ghp_$(printf 'b%.0s' $(seq 1 36))"
echo "const k = '$KEY'" > 'src/novo arquivo.ts'; echo local > ignored.txt; echo 'TOKEN=y' > .env
CR(){ python3 "$REPO/skills/cross-review/scripts/cross_review.py" "$@"; }

OUT="$(CR --with agy 2>&1)"; RC=$?
check "without --send nothing runs, and the preview names files and vendor" '[ $RC -eq 0 ] && [ ! -e "$SEEN/args" ] && grep -q "src/a.ts" <<<"$OUT" && grep -q "Google" <<<"$OUT" && grep -q "Nothing was sent" <<<"$OUT"'
check "a changed credential file is announced as not sent" 'grep -q "never sent (credentials): .env" <<<"$OUT"'

OUT="$(cd src && CR --with claude --send --model opus --focus "limit is 10; token $KEY" 2>&1)"; RC=$?
D="$SEEN/copy/REVIEW.diff"
check "claude: review printed, exit 0" '[ $RC -eq 0 ] && grep -q "VERDICT: APPROVE" <<<"$OUT"'
check "claude: restricted, reading tools only, no MCP" 'grep -qx -- "--restricted" "$SEEN/args" && grep -qx "Read,Grep,Glob" "$SEEN/args" && grep -qx -- "--strict-mcp-config" "$SEEN/args" && grep -qx opus "$SEEN/args"'
check "it runs in a copy outside the repository, deleted afterwards" '! grep -q "^$WORK/p" "$SEEN/cwd" && [ ! -e "$(cat "$SEEN/cwd")" ]'
check "the diff has committed and untracked work" 'grep -q "^+export const a = 2" "$D" && grep -q "novo arquivo.ts" "$D"'
check "REVIEW.files lists what the reviewer can open" 'grep -qx "src/a.ts" "$SEEN/copy/REVIEW.files" && ! grep -q "env" "$SEEN/copy/REVIEW.files"'
check "secrets are redacted in the diff, the files and the focus" '! grep -rqF "$KEY" "$SEEN" && grep -q "redacted" "$D"'
check "credentials, ignored files, agent config and symlinks stay out" '[ ! -e "$SEEN/copy/.env" ] && [ ! -e "$SEEN/copy/ignored.txt" ] && [ ! -e "$SEEN/copy/.agents" ] && [ ! -L "$SEEN/copy/link" ] && ! grep -q "TOKEN=" "$D" && [ -f "$SEEN/copy/src/a.ts" ]'

CR --with agy --send >/dev/null 2>&1
check "agy: writing, shell and URLs denied, home and repository unreadable" 'for r in "write_file(\*)" "command(\*)" "edit_file(\*)" "read_url(\*)" "mcp(\*)" "read_file($HOME)" "read_file($WORK/p)"; do grep -q "\"$r\"" "$SEEN/args" || exit 1; done' 
CR --with agy --base HEAD --send >/dev/null 2>&1
check "--base HEAD covers only uncommitted work" '! grep -q "export const a = 2" "$D" && grep -q "novo arquivo" "$D"'
OUT="$(FAKE_OUT='**VERDICT: CHANGES**' CR --with agy --send 2>&1)"; RC=$?
check "a verdict in bold counts" '[ $RC -eq 0 ]'
OUT="$(FAKE_OUT='agy: no output produced' CR --with agy --send 2>&1)"; RC=$?
check "exit 0 without a verdict is a failed review" '[ $RC -eq 3 ] && grep -q "no finished review" <<<"$OUT"'
FAKE_RC=1 CR --with claude --send >/dev/null 2>&1; RC=$?
check "a reviewer that fails is a failed review" '[ $RC -eq 3 ]'
OUT="$(FAKE_SLEEP=20 CR --with claude --send --timeout 1 2>&1)"; RC=$?  # portable-ok: option of cross_review.py, not coreutils
check "timeout stops the reviewer" '[ $RC -eq 3 ] && grep -q "no answer after 1s" <<<"$OUT"'
FAKE_TOUCH="$WORK/p/src/a.ts" CR --with agy --send >/dev/null 2>&1; RC=$?
check "a repository that changed meanwhile is reported" '[ $RC -eq 4 ]'
OSFORGE_CROSS_REVIEW=1 CR --with agy >/dev/null 2>&1; RC=$?
check "a reviewer cannot start another review" '[ $RC -eq 2 ]'
CR --with agy --base --output=x >/dev/null 2>&1; RC=$?; CR --with agy --base nope >/dev/null 2>&1; RC2=$?
check "an invalid base is refused" '[ $RC -eq 2 ] && [ $RC2 -eq 2 ]'
PW=hunter2secret
printf 'DB_PASSWORD=%s\n{"password": "%s"}\nconst stripe_token = "%s"\nfunction f(password: string) {}\n' $PW $PW $PW > src/conf.txt
echo "$PW" > prod.env; echo "$PW" > secrets.yml; echo rules > AGENTS.md; head -c 1100000 /dev/zero | tr '\0' z > big.txt
git init -q nested; echo x > nested/f
OUT="$(CR --with agy --send 2>&1)"
check "passwords in .env, JSON and code forms are redacted, types are not" '! grep -rqF "$PW" "$SEEN/copy" && [ "$(grep -c "redacted:secret" "$SEEN/copy/src/conf.txt")" -eq 3 ] && grep -q "password: string" "$SEEN/copy/src/conf.txt"'
check "files over 1 MB and nested repositories are announced, not sent" 'grep "NOT reviewed" <<<"$OUT" | grep big.txt | grep -q nested/ && [ ! -e "$SEEN/copy/big.txt" ] && ! grep -q zzzz "$D"'
check "the project rules are material, not rules for the reviewer" '[ -f "$SEEN/copy/AGENTS.md.txt" ] && [ ! -e "$SEEN/copy/AGENTS.md" ]'
rm -rf nested big.txt prod.env secrets.yml
OUT="$(FAKE_OUT='VERDICT: APPROVE   or   VERDICT: CHANGES\nreading now' CR --with agy --send 2>&1)"; RC=$?
check "a repeated answer format is not a verdict" '[ $RC -eq 3 ]'
OUT="$(FAKE_RC=1 FAKE_TOUCH="$WORK/p/src/a.ts" CR --with agy --send 2>&1)"; RC=$?
check "a failed review of a repository that changed reports both" '[ $RC -eq 4 ] && grep -q "no finished review" <<<"$OUT" && grep -q "repository changed" <<<"$OUT"'
mkdir -p "$HOME/tmp"; rm -f "$SEEN/args"; TMPDIR="$HOME/tmp" CR --with agy --send >/dev/null 2>&1; RC=$?
check "agy is refused when the copy would be inside the home folder" '[ $RC -eq 2 ] && [ ! -e "$SEEN/args" ] && [ -z "$(ls "$HOME/tmp")" ]'
rm -f "$SEEN/cwd"; FAKE_SLEEP=31.7 python3 "$REPO/skills/cross-review/scripts/cross_review.py" --with agy --send >/dev/null 2>&1 & P=$!
for _ in $(seq 1 50); do [ -s "$SEEN/cwd" ] && [ -d "$SEEN/copy" ] && break; sleep 0.1; done
sleep 0.5; kill -TERM $P; wait $P 2>/dev/null; sleep 0.3
check "a terminated run leaves no copy and no reviewer" '[ -s "$SEEN/cwd" ] && [ ! -e "$(cat "$SEEN/cwd")" ] && ! pgrep -f "sleep 31.7" >/dev/null'
git stash -qu; git checkout -q main; echo m > only-main.txt; g add -A; g commit -qm m2; git checkout -q feat; git stash pop -q 2>/dev/null
OUT="$(CR --with agy --base main 2>&1)"
check "--base main ignores what main gained since the branch" 'grep -q "src/a.ts" <<<"$OUT" && ! grep -q only-main <<<"$OUT"'
g add -A -f; g commit -qm three; OUT="$(CR --with agy --base HEAD 2>&1)"; RC=$?
check "nothing to review → exit 2" '[ $RC -eq 2 ] && grep -q "nothing to review" <<<"$OUT"'
for f in agents/orchestrator/AGENT.md agents/orchestrator/plan-templates/standard.md agents/orchestrator/plan-templates/complex.md \
  agy/rules/AGENTS.md claude-code/CLAUDE.md commands/spec-implement.md; do
  check "workflow step present: $f" 'grep -q "cross-review" "$REPO/$f"'
done
echo "══ cross-review: $PASS ok, $FAIL failure(s)"
[ "$FAIL" -eq 0 ]
