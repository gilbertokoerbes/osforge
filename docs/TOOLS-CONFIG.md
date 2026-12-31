# TOOLS-CONFIG.md
## O que cada ferramenta carrega — Fonte única: osforge/

**Atualizado automaticamente pelo `deploy.sh`. Não edite manualmente.**

---

## Claude Code (`~/.claude/`)

| Artefato | Origem no Repo | Destino |
|----------|---------------|---------|
| CLAUDE.md | `claude-code/CLAUDE.md` | `~/.claude/CLAUDE.md` |
| SKILLS.md | `claude-code/SKILLS.md` | `~/.claude/SKILLS.md` |
| 11 agentes | `agents/*.md` | `~/.claude/agents/` |
| 9 commands spec:* | `commands/*.md` | `~/.claude/commands/` |
| 3 hook scripts | `hooks/*.sh` | `~/.claude/hooks/` |
| Hooks config | `hooks/hooks-claude-code.json` | merged em `~/.claude/settings.json` |

**MCPs** (configurados em `~/.claude.json`, bloco `mcpServers`):
- Context7, Github, Supabase, Prisma-Local, Prisma-Remote, Shadcn, Browsermcp, next-devtools

**Cadeia de carregamento:**
1. Claude Code lê `~/.claude/CLAUDE.md` ao iniciar sessão global
2. `@SKILLS.md` no CLAUDE.md injeta 26 skills inline (inclui tlc-spec-driven)
3. Agentes são sugeridos proativamente via campo `description` do frontmatter
4. Commands `spec:*` ficam disponíveis via `/` prefix em qualquer sessão
5. Hooks disparam em `PostToolUse` (Write/Edit) e `PreToolUse` (Bash)

---

## Antigravity CLI (`~/.gemini/config/plugins/osforge/`)

Plugin nativo gerado por `scripts/build-agy-plugin.py`. O mapa completo, com o que está portado,
parcial ou ausente, fica em `docs/AGY.md`.

---

## Projetos (sem Camada 3)

Projetos **não têm** `.claude/agents/`, `.claude/skills/` ou `.claude/commands/`.

O que projetos **podem ter**:
- `CLAUDE.md` — Contexto específico do projeto (stack, padrões, comandos úteis)
- `settings.local.json` — Configuração local do Claude Code (não versionada)
- `.specs/` — Artefatos de features (gerados pelo sistema spec:*)
- `tasks/todo.md` e `tasks/lessons.md` — Gestão de tarefas e aprendizados

---

## Como Fazer Deploy

```bash
# Sincronizar tudo (repositório → ~/.claude/ e plugin do Antigravity)
cd ~/Development/osforge
./deploy.sh

# Apenas Claude Code
./deploy.sh --claude-only

# Apenas Antigravity
./deploy.sh --agy-only

# Dry run (sem alterações)
./deploy.sh --dry-run
```

---

## Sistema Spec Unificado

```
Interface de execução:  /spec-discover, /spec-specify, /spec-design,
                        /spec-tasks, /spec-implement, /spec-clarify,
                        /spec-checklist, /spec-constitution, /spec-measure

Especificação:          skills/tlc-spec-driven/SKILL.md (via @SKILLS.md)

Estrutura de pastas:    .specs/
                        ├── memory/
                        │   └── constitution.md   (spec-constitution)
                        ├── project/
                        │   ├── PROJECT.md
                        │   ├── STATE.md           (gerenciado manualmente)
                        │   └── DECISIONS.md
                        └── features/
                            └── [feature-name]/
                                ├── discovery.md   (spec-discover)
                                ├── spec.md        (spec-specify)
                                ├── design.md      (spec-design)
                                ├── tasks.md       (spec-tasks)
                                ├── validation.md  (spec-implement)
                                ├── measure.md     (spec-measure)
                                └── checklist.md   (spec-checklist)
```

> **Nota:** `$HOME` em `hooks.json` e `settings.json` é literal intencional.
> O Claude Code passa o `command` para `/bin/sh -c`, que expande `$HOME`.
> Ferramentas que leiam o JSON diretamente verão o path não expandido — isso é esperado.
