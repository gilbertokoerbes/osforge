---
description: Phase 2 — Creates the technical design: architecture, data model, API contracts, and technical decisions with documented trade-offs. Use after /spec-specify. Triggers: "design", "feature architecture", "data model", "API contracts", "/spec-design [feature]".
---

## Required context
Read before executing:
- `.specs/features/[feature]/spec.md` — requirements and acceptance criteria
- `.specs/memory/constitution.md` — project architecture standards
- The data schema (`schema.prisma`, migrations, models) — current data model
- `.specs/codebase/ARCHITECTURE.md` (if it exists) — current architecture

## Phase: Phase 2 — Design

## Expected output
`.specs/features/[feature-name]/design.md`

## Process

1. **Load spec.md**: Read the functional requirements and acceptance criteria to guide the design decisions.

2. **Analyze the current schema**: Read the project's schema or migrations before proposing changes. If a read-only database tool is available, verify the real state.

3. **Create `design.md`**:

```markdown
# Design: [Feature Name]
**Feature:** [feature-name] | **Date:** [YYYY-MM-DD] | **Status:** Draft
**Reference:** [spec.md]

## Architecture

### Data Flow
[One paragraph. The verified diagram lives under ## Diagrams — do not draw it here]

### Components Involved
- **[Component/module]**: [responsibility in this feature]
- Entry points: [routes, handlers or actions, in the style the project already uses, and in which file]
- UI components: [if any — which ones and where state lives]

## Data Model

### Schema Changes
```
[New tables or fields, in the project's schema language]
```

### Required Migrations
- [Describe each migration in natural language]

### Tenant Isolation (if multi-tenant)
- [How this data stays separate in the project's model: tenant filter and row-level policy, or schema/database per tenant]

## Contracts

### Entry Points
```
[Method and path, or function signature: input, output, error codes, who may call it]
```

### Types
```
[Shared types, in the project's language]
```

## Technical Decisions

### Decision 1: [Title]
- **Context:** [Why this decision was necessary]
- **Options considered:**
  - A: [description] — Pros: [...] Cons: [...]
  - B: [description] — Pros: [...] Cons: [...]
- **Decision:** [Which option and why]
- **Consequences:** [What this decision implies for the future]

## Impact on Existing Features
- [Affected feature/component]: [how it is impacted, whether it requires changes]
- No impact: [areas checked and confirmed unaffected]

## Constitution Check
- [ ] Design respects [architectural principle from the constitution]
- [ ] No undocumented exception to the defined standards

## Diagrams
[Receipt lines written by the `system-diagrams` skill — never a hand-drawn Mermaid block]
```

4. **Diagrams** (skill `system-diagrams`): deliver `.specs/features/[feature-name]/diagrams/[feature-name].architecture.json` + `.html`, and a `sequence` or `dataflow` when the feature has a non-trivial request/data path. Every node must trace to `design.md` or existing code. Paste the receipt lines (Archify version, spec/artifact sha256, checks) into `## Diagrams`; if the engine is unavailable, fall back to Mermaid labelled `unverified` and open a task to replace it.

5. **Confirm**: Present the design together with the delivered diagram(s). For decisions with significant trade-offs, present the options explicitly and wait for confirmation before recording the decision in the file. Suggest next step: `/spec-tasks [feature-name]`.

## Rules
- Every decision with non-trivial alternatives must be documented as an ADR (Architecture Decision Record)
- Use the entry-point style, ORM and deploy tool the project already has; a new one is a decision that needs an ADR
- Every design that touches tenant data states how isolation holds
- Do not implement code in this phase — only contracts and types
- A diagram without a `deliver` receipt is not a diagram (skill `system-diagrams`)
