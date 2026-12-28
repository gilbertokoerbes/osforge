---
name: stack-nextjs-supabase
description: Conventions for projects on Next.js App Router with Prisma, Supabase, Bun, shadcn/ui and Vercel. Use in those projects when writing or reviewing Server Actions, Server Components, Prisma schemas, migrations or RLS policies. Not for other stacks (Vite, Express, Lambda, Aurora).
---

# Stack: Next.js, Prisma, Supabase

Part of the `nextjs-supabase` pack. It applies only to a project that uses this stack. The project's
own rules win over it.

Before the first change, read [`references/patterns.md`](references/patterns.md): stack, project
layout, Server Actions, performance, shadcn/ui, database and RLS.

## Essentials

- **Commands**: `bun run test`, `bun run lint`, `bun run build`, `bunx tsc --noEmit`. If the lockfile
  is not Bun's, use the package manager it names.
- **Mutations**: Server Actions. Route Handlers only for webhooks and external clients. Each action
  authenticates, validates with Zod, authorizes, executes and revalidates.
- **Components**: Server Components by default; `"use client"` only for hooks, events and browser APIs.
- **Tenant data**: RLS on every table with tenant or sensitive data, one policy per operation. Test it
  as a regular user, because the service role bypasses it.
- **Prisma does not apply RLS by itself**: it connects as a database role, not as the signed-in user.
  Keep the tenant filter in every query.
- **Connections**: pooled port 6543 for the application, direct port 5432 for migrations.
