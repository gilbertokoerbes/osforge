# Deployment Procedures

**Trigger:** Deployment, release process, rollback, blue-green, canary deployment.

---

## Deployment Strategies

| Strategy | Risk | Rollback | Use Case |
|----------|------|----------|----------|
| **Direct** | High | Manual | Dev/staging |
| **Blue-Green** | Low | Instant | Production |
| **Canary** | Low | Gradual | High traffic |
| **Rolling** | Medium | Manual | Kubernetes |

---

## Safe Deployment Workflow

```
1. Pre-deploy checks
   └── Tests pass
   └── Types pass
   └── Lint pass
   └── Build succeeds

2. Deploy to staging
   └── Smoke tests
   └── Integration tests

3. Deploy to production
   └── Feature flags (if applicable)
   └── Canary (small percentage)
   └── Full rollout

4. Post-deploy verification
   └── Health checks
   └── Error monitoring
   └── Metrics dashboards
```

---

## AWS Deployment with Terraform

```bash
terraform plan -out=tfplan        # read it; stop on delete/replace of data or identity
terraform show -json tfplan       # input for an automatic check
terraform apply tfplan            # from CI, after a human approves

aws s3 sync dist/ s3://<bucket> --exclude index.html --cache-control "public,max-age=31536000,immutable"
aws s3 cp dist/index.html s3://<bucket>/index.html --cache-control "no-cache"
aws cloudfront create-invalidation --distribution-id <id> --paths /index.html
```

### Secrets
Keep them in SSM Parameter Store or Secrets Manager and read them at runtime. For Vercel projects, see `vercel-deploy`.

---

## Rollback Procedures

### AWS
- **Lambda**: point the alias, or the Terraform variable, to the previous artifact and apply
- **Frontend**: publish the previous build again and invalidate `index.html`
- **Database**: roll forward with a new migration; restore a snapshot only for data loss

### Git-based
```bash
# Revert last commit
git revert HEAD
git push

# Redeploy previous version
git checkout <commit-hash>
git push --force-with-lease
```

---

## Health Checks

```typescript
// app/api/health/route.ts
export async function GET() {
  try {
    // Check database
    await prisma.$queryRaw`SELECT 1`

    // Check external services
    const supabase = await supabaseClient.auth.getSession()

    return Response.json({
      status: 'healthy',
      timestamp: new Date().toISOString(),
      checks: {
        database: 'ok',
        auth: 'ok',
      }
    })
  } catch (error) {
    return Response.json({
      status: 'unhealthy',
      error: error.message,
    }, { status: 503 })
  }
}
```

---

## Verification Steps

### Pre-deploy
- [ ] All tests pass
- [ ] TypeScript compiles
- [ ] No lint errors
- [ ] Build succeeds locally
- [ ] Environment variables set

### Post-deploy
- [ ] Health endpoint returns 200
- [ ] Critical user flows work
- [ ] No new errors in monitoring
- [ ] Metrics look normal
- [ ] Logs show no anomalies

---

## Feature Flags

```typescript
// lib/flags.ts
export const flags = {
  newCheckout: process.env.NEXT_PUBLIC_FLAG_NEW_CHECKOUT === 'true',
  betaFeatures: process.env.NEXT_PUBLIC_FLAG_BETA === 'true',
}

// Usage
if (flags.newCheckout) {
  return <NewCheckout />
}
return <OldCheckout />
```
