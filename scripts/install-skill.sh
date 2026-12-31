#!/usr/bin/env bash
# install-skill.sh — Puxa uma skill de DOMÍNIO do repo OSForge para o projeto atual.
#
# Model A: só as skills do core (claude-code/skills-core.txt) ficam globais em
# ~/.claude/skills. As demais permanecem no repo e são instaladas por projeto,
# sob demanda, com este helper — em <projeto>/.claude/skills/, onde a descoberta
# nativa do Claude Code as encontra e passa a dispará-las por trigger.
#
# Uso:
#   install-skill.sh <nome|termo> [nome2 ...]   # instala no cwd (.claude/skills)
#   install-skill.sh --list <termo>             # só lista candidatos, não copia
#   install-skill.sh --target <dir> <nome>      # destino explícito
#   install-skill.sh --global <nome>            # instala em ~/.claude/skills
#   install-skill.sh --agy <nome>               # Antigravity: instala em .agents/skills
#   install-skill.sh --pack <pacote>            # instala as skills de packs/<pacote>.txt
#   install-skill.sh --packs                    # lista os pacotes
#
# Skills externas (packs/external-skills.tsv) são baixadas do repositório de origem, no commit
# fixado, e copiadas com a licença. Precisam de rede e git; o cache fica em ~/.osforge/external.
#
# Resolve o path via INDICE-SKILLS.json (match exato de name → depois substring).
set -euo pipefail

# Resolução do repo, em ordem: override explícito → posição do script (uso a
# partir do próprio repo) → âncora escrita pelo deploy (uso a partir de
# ~/.local/bin, onde "../" seria ~/.local e não acharia skills/).
REPO="${OSFORGE_REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
if [ ! -f "$REPO/INDICE-SKILLS.json" ] && [ -f "$HOME/.osforge/repo-path" ]; then
  REPO="$(cat "$HOME/.osforge/repo-path")"
fi
if [ ! -f "$REPO/INDICE-SKILLS.json" ]; then
  echo "erro: repo OSForge não encontrado (tentei '$REPO')." >&2
  echo "      rode ./deploy.sh no repo, ou exporte OSFORGE_REPO=/caminho/do/osforge" >&2
  exit 1
fi
INDEX="$REPO/INDICE-SKILLS.json"
SKILLS_DIR="$REPO/skills"
EXTERNAL="$REPO/packs/external-skills.tsv"

TARGET="$PWD/.claude/skills"
LIST_ONLY=false
declare -a TERMS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --list)   LIST_ONLY=true; shift ;;
    --global) TARGET="$HOME/.claude/skills"; shift ;;
    --agy)    TARGET="$PWD/.agents/skills"; shift ;;
    --target) TARGET="$2"; shift 2 ;;
    --packs)
      for p in "$REPO"/packs/*.txt; do echo "   $(basename "$p" .txt)  →  $(sed -n '1s/^# *//p' "$p")"; done; exit 0 ;;
    --pack)
      PACK="$REPO/packs/${2:-}.txt"
      case "${2:-}" in ""|*/*) PACK="" ;; esac
      [ -f "$PACK" ] || { echo "❌ pacote não encontrado: '${2:-}' (veja --packs)" >&2; exit 1; }
      while IFS= read -r _line || [ -n "$_line" ]; do
        case "$_line" in ""|\#*) ;; *) TERMS+=("$_line") ;; esac
      done < "$PACK"
      shift 2 ;;
    --help|-h)
      sed -n '2,24p' "$0"; exit 0 ;;
    *) TERMS+=("$1"); shift ;;
  esac
done

[ -f "$INDEX" ] || { echo "❌ INDICE-SKILLS.json não encontrado. Rode: python3 scripts/_extract_index.py" >&2; exit 1; }
[ ${#TERMS[@]} -gt 0 ] || { echo "Uso: install-skill.sh <nome|termo> [...]  (--list para só buscar)"; exit 1; }

# resolve_paths <termo> → imprime local_path(s) relativos a skills/, um por linha
resolve_paths() {
  python3 - "$INDEX" "$1" <<'PY'
import json, sys
idx = json.load(open(sys.argv[1]))
term = sys.argv[2].lower()
exact = [x for x in idx if x.get('name','').lower() == term]
subs  = [x for x in idx if term in x.get('name','').lower()
         or term in x.get('description','').lower()]
chosen = exact if exact else subs
seen=set(); out=[]
for x in chosen:
    lp = x.get('local_path','')
    if lp.startswith('skills/'): lp = lp.split('skills/',1)[1]
    if lp and lp not in seen:
        seen.add(lp); out.append(f"{x.get('name','?')}\t{lp}")
print("\n".join(out))
PY
}

# external_row <nome> → linha do catálogo de skills externas, ou nada
external_row() { [ -f "$EXTERNAL" ] && awk -F'\t' -v n="$1" '!/^#/ && $1==n {print; exit}' "$EXTERNAL"; }

# install_external <nome> <repositório> <commit> <caminho> <licença>
# Baixa só a pasta da skill. O commit é um hash completo: o conteúdo não muda sem mudar o catálogo.
install_external() {
  local name="$1" url="$2" sha="$3" path="$4" lic="$5" cache dest tmp f
  dest="$TARGET/$name"
  if [ -e "$dest" ] && [ ! -f "$dest/.osforge-source" ]; then
    echo "⚠️  $dest já existe e não foi instalada por aqui; não alterei" >&2; return 1
  fi
  cache="$HOME/.osforge/external/$sha"
  if [ ! -d "$cache/.git" ]; then
    mkdir -p "$cache" && git -C "$cache" init -q && git -C "$cache" remote add origin "$url" || return 1
  fi
  if [ ! -f "$cache/$path/SKILL.md" ]; then
    echo "⬇️  $name ← $url (${sha:0:7})"
    printf '/%s/\n/LICENSE\n/NOTICE\n' "$path" >> "$cache/.osforge-paths"
    git -C "$cache" sparse-checkout set --no-cone --stdin < "$cache/.osforge-paths" &&
      git -C "$cache" fetch -q --depth 1 --filter=blob:none origin "$sha" &&
      git -C "$cache" -c advice.detachedHead=false checkout -q "$sha" || {
        echo "❌ não consegui baixar $name de $url" >&2; return 1; }
  fi
  [ "$(git -C "$cache" rev-parse HEAD)" = "$sha" ] && [ -f "$cache/$path/SKILL.md" ] || {
    echo "❌ $name não está em $path no commit $sha" >&2; return 1; }
  if [ -n "$(find "$cache/$path" -type l | head -1)" ]; then
    echo "❌ $name contém links simbólicos; não instalei" >&2; return 1
  fi
  tmp="$TARGET/.$name.tmp.$$"
  cp -R "$cache/$path" "$tmp" || { rm -rf "$tmp"; return 1; }
  for f in LICENSE NOTICE; do
    if [ -f "$cache/$f" ] && [ ! -e "$tmp/$f" ]; then cp "$cache/$f" "$tmp/$f"; fi
  done
  printf 'repository: %s\ncommit: %s\npath: %s\nlicense: %s\n' "$url" "$sha" "$path" "$lic" > "$tmp/.osforge-source"
  rm -rf "$dest" && mv "$tmp" "$dest" || return 1
  echo "✅ $name → $dest"
}

# Só cria o destino quando vai mesmo instalar: `--list` é uma consulta e não deve
# deixar um .claude/skills vazio em qualquer diretório de onde foi chamado.
$LIST_ONLY || mkdir -p "$TARGET"
installed=0; failed=0
for term in "${TERMS[@]}"; do
  row="$(external_row "$term" || true)"
  if [ -n "$row" ] && ! $LIST_ONLY; then
    IFS=$'\t' read -r x_name x_url x_sha x_path x_lic <<< "$row"
    if install_external "$x_name" "$x_url" "$x_sha" "$x_path" "$x_lic"; then installed=$((installed+1)); else failed=1; fi
    continue
  fi
  found_ext=false
  if $LIST_ONLY && [ -f "$EXTERNAL" ]; then
    while IFS=$'\t' read -r x_name x_url x_sha x_path x_lic; do
      case "$x_name" in \#*|"") ;; *"$term"*) echo "   $x_name  →  $x_url (externa, baixada ao instalar)"; found_ext=true ;; esac
    done < "$EXTERNAL"
  fi
  # `mapfile` é bash 4+; o /bin/bash do macOS é 3.2 e este script é deployado em
  # ~/.local/bin, ou seja, roda na máquina do usuário. Laço de leitura equivalente.
  # (scripts/check-portability.py impede que isso volte.)
  hits=()
  while IFS= read -r _line; do
    [ -n "$_line" ] && hits+=("$_line")
  done < <(resolve_paths "$term")
  if [ ${#hits[@]} -eq 0 ]; then
    $found_ext || echo "⚠️  nenhuma skill casa com: $term" >&2
    continue
  fi
  if [ ${#hits[@]} -gt 1 ] && ! $LIST_ONLY; then
    echo "🔎 '$term' casou com ${#hits[@]} skills — refine ou use --list:" >&2
    printf '   %s\n' "${hits[@]}" >&2
    continue
  fi
  for h in "${hits[@]}"; do
    name="${h%%$'\t'*}"; rel="${h##*$'\t'}"
    if $LIST_ONLY; then echo "   $name  →  skills/$rel"; continue; fi
    src="$SKILLS_DIR/$rel"
    [ -d "$src" ] || { echo "⚠️  path ausente no repo: $rel" >&2; continue; }
    # "/." para que reinstalar atualize a pasta em vez de criar outra dentro dela
    mkdir -p "$TARGET/$(basename "$rel")" && cp -a "$src/." "$TARGET/$(basename "$rel")/"
    echo "✅ $name → $TARGET/$(basename "$rel")"
    installed=$((installed+1))
  done
done

$LIST_ONLY && exit 0
[ "$installed" -gt 0 ] && echo "" && echo "$installed skill(s) instalada(s). Reinicie a sessão do agente para a descoberta nativa indexá-las."
exit $failed
