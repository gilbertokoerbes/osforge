#!/usr/bin/env bash
# test-memory-scope.sh — which project a memory belongs to, and which ones a recall may see (ADR-021).
# Real osforge-db on a temp HOME, stdlib only (lexical recall), offline. Usage: tests/test-memory-scope.sh
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
check(){ if eval "$2"; then PASS=$((PASS+1)); echo "  ✅ $1"; else FAIL=$((FAIL+1)); echo "  ❌ $1"; fi; }
export HOME="$WORK/home" OSFORGE_EMBED=off OSFORGE_VECTOR=sqlite OSFORGE_BRAIN_PYTHON="$WORK/none"
unset OSFORGE_PROJECT OSFORGE_DB OSFORGE_CONFIG OSFORGE_BRAIN
mkdir -p "$HOME" "$WORK/w/alfa/src" "$WORK/w/beta" "$WORK/w/plain/inner" "$WORK/out"
for p in alfa beta; do git init -q "$WORK/w/$p"; done
in_(){ local d="$1"; shift; (cd "$WORK/$d" && python3 -S "$REPO/scripts/osforge-db.py" "$@"); }
seen(){ python3 -c "import json,sys; print(','.join(sorted({str(r['project']) for r in json.loads(sys.stdin.read() or '[]')})))"; }
lines(){ grep -c . "$HOME/.osforge/brain.jsonl" 2>/dev/null || true; }
in_ w/alfa upsert-project alfa "a" standard active --root=. >/dev/null
in_ w/beta upsert-project beta "b" standard active --root=. >/dev/null

in_ w/alfa/src remember "login usa Cognito" --kind=knowledge >/dev/null
in_ w/beta remember "login usa Auth0" --kind=knowledge >/dev/null
in_ w/beta remember "login exige MFA" --kind=knowledge --global >/dev/null
in_ out remember "login via PKCE" --kind=technique --project=alfa >/dev/null
check "remember files a memory under the project of the directory, subfolders included" '[ "$(in_ out --json recall login --all-projects 2>/dev/null | seen)" = "None,alfa,beta" ] && [ "$(in_ out --json recall Cognito --project=alfa 2>/dev/null | seen)" = "alfa" ]'
check "recall in a project: its own and the global memories, never another project" '[ "$(in_ w/alfa/src --json recall login 2>/dev/null | seen)" = "None,alfa" ]'
check "--project returns only that project" '[ "$(in_ w/alfa --json recall login --project=beta 2>/dev/null | seen)" = "beta" ]'
check "--global returns only global memories" '[ "$(in_ w/alfa --json recall login --global 2>/dev/null | seen)" = "None" ]'
check "outside a project: only global memories, and a note" '[ "$(in_ out --json recall login 2>"$WORK/err" | seen)" = "None" ] && grep -q "not in a registered project" "$WORK/err"'
N="$(lines)"
OUT="$(in_ out remember "perdida" --kind=knowledge 2>&1)"; RC=$?
check "remember outside a project is refused, not filed as global" '[ $RC -ne 0 ] && [ "$(lines)" = "$N" ] && grep -q -- "--global" <<<"$OUT"'
OUT="$(in_ w/alfa remember "erro" --kind=knowledge --project=alfaa 2>&1)"; RC=$?
check "a misspelled project is refused and the registered ones are listed" '[ $RC -ne 0 ] && [ "$(lines)" = "$N" ] && grep -q "alfa, beta" <<<"$OUT"'
in_ w/alfa recall login --project=alfaa >/dev/null 2>&1; RC=$?
check "recall of an unknown project is an error, not an empty answer" '[ $RC -ne 0 ]'
in_ w/alfa recall login --project=alfa --global >/dev/null 2>&1; RC=$?
in_ w/alfa remember "x" --kind=knowledge --all-projects >/dev/null 2>&1; RC2=$?
check "conflicting flags are refused" '[ $RC -ne 0 ] && [ $RC2 -ne 0 ] && [ "$(lines)" = "$N" ]'
check "OSFORGE_PROJECT wins over the directory" '[ "$(OSFORGE_PROJECT=beta in_ w/alfa --json recall login 2>/dev/null | seen)" = "None,beta" ]'

in_ w upsert-project pai "p" standard active --root="$WORK/w" >/dev/null
in_ w/plain/inner upsert-project interno "i" standard active --root="$WORK/w/plain/inner" >/dev/null
who(){ python3 -c "import json,sys; print(json.loads(sys.stdin.read() or '{}').get('slug'))" < <(cd "$WORK/$1" && python3 "$REPO/hooks/lib/project_id.py" .); }
in_ w/plain/inner remember "nota profunda" --kind=knowledge >/dev/null
check "nested roots: the deepest one wins, with or without git" '[ "$(in_ out --json recall profunda --all-projects 2>/dev/null | seen)" = "interno" ] && [ "$(in_ w/alfa --json recall Cognito 2>/dev/null | seen)" = "alfa" ]'
check "the hooks resolve the same project" '[ "$(OSFORGE_DB="$HOME/.osforge/osforge.db" who w/plain/inner)" = "interno" ] && [ "$(who w/alfa/src)" = "alfa" ] && [ "$(who w/plain)" = "pai" ]'
echo "══ memory-scope: $PASS ok, $FAIL failure(s)"
[ "$FAIL" -eq 0 ]
