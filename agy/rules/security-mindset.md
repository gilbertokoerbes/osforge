---
trigger: glob
globs: "**/*.ts,**/*.tsx,**/api/**,**/.env*"
description: "Security as a permanent property of the code — fail-secure defaults, checklist by context, rationalizations to reject. Apply in API entry points, auth, env handling and code review."
---

# Security — Permanent Mindset

Security is not a separate phase of development — it is a property of every line of code. Every implementation must be secure by default.

---

## Secure Defaults (Fail-Secure)

The difference between secure and vulnerable often lies in the defaults:

```typescript
// ❌ FAIL-OPEN (VULNERABLE)
const SECRET = process.env.KEY || 'default-secret'
// App runs with a weak secret in production

// ✅ FAIL-SECURE (SECURE)
const SECRET = process.env.KEY!
// App crashes if config is missing — this is the correct behavior
```

**Absolute rule**: Never use default values for secrets, tokens, or API keys that would allow the application to run insecurely.

---

## Security Checklist by Context

### Auth & Sessions
- Validate authentication and authorization at **every** entry point — routes, handlers, actions, webhooks, middleware
- Treat every function reachable over the network as a public endpoint
- Expire sessions appropriately; do not trust tokens without server-side validation
- Tenant data: verify that the project's isolation model holds (see below)

### Input & Data
- Validate and sanitize all user input with Zod **at the entry point**
- Always use Prisma or parameterized queries — never concatenate strings in SQL queries
- Return generic errors to the client — never expose stack traces or internal details

### Infrastructure
- Configure proper CORS and CSP headers; never use `*` in production
- Be wary of dependencies with few downloads or maintained by a single dev
- Protect `.env`, `.env.local` and any file with secrets from version control

### Review Mode — Complete Checklist

When reviewing code (Part 12.3):

- [ ] **Correctness**: Does the code do what it should? Does it cover edge cases?
- [ ] **Security**: Inputs validated with Zod? Auth checked at entry points? Secrets protected? Fail-secure defaults?
- [ ] **Performance**: Fetch waterfalls? Bloated bundles? Barrel imports? Unnecessary re-renders? N+1 queries?
- [ ] **Readability**: Clear names? Single responsibility? Justified complexity? Files ≤300 lines?
- [ ] **Tests**: Adequate coverage? Do tests test behavior, not implementation?
- [ ] **DRY**: Duplication detected? Extraction opportunities?
- [ ] **Accessibility**: components used correctly? ARIA labels? Keyboard navigation?

---

## Rationalizations to Reject

These are common excuses that open gaps. Reject them all:

| Rationalization | Why it's false |
|---|---|
| "It's just a development default" | If it reaches production code, it's a vulnerability |
| "The prod config overrides it" | Prove it with a code trace; many apps fail silently |
| "It will never run without config" | Prove it. Defensive code > optimistic assumptions |
| "It's behind authentication" | Defense in depth; a compromised session still exploits weak defaults |
| "We'll fix it before release" | Document and fix it now; "later" rarely arrives |
| "The information is public anyway" | A metadata leak can be used for reconnaissance |

---

## Tenant Isolation

Find out how the project separates tenants, and keep that model:

- **Shared tables**: a tenant filter in every query, plus row-level policies where the database and access path support them.
- **Schema or database per tenant**: the connection is chosen from the verified identity, never from client input. Row-level policies are not required, so do not report their absence as a finding.
- **Either way**: a test proves that tenant A cannot read or change tenant B's data.
