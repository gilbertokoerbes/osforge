#!/usr/bin/env bash
# test-gateguard-infra.sh — GateGuard on infrastructure, cloud and deployment commands.
# Classification only: every command below is a string and nothing is executed. Offline.
# Usage: ./tests/test-gateguard-infra.sh
set -uo pipefail
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/hooks/gateguard.py"
GATEGUARD_HOOK="$HOOK" python3 -B - <<'PY'
import importlib.util, os, sys, time
spec = importlib.util.spec_from_file_location("gg", os.environ["GATEGUARD_HOOK"])
gg = importlib.util.module_from_spec(spec); spec.loader.exec_module(gg)

BLOCK = r'''
terraform destroy
terraform apply
terraform apply -auto-approve
terraform -chdir=terraform/tenants apply plan.tfplan
terraform state rm module.db
terraform workspace delete old
tofu destroy
terragrunt run-all apply
terragrunt run --all destroy
cd infra && terraform destroy
AWS_PROFILE=prod terraform apply
sudo -u deploy terraform destroy
timeout 60 terraform apply  # portable-ok: test data, never executed
aws-vault exec prod -- terraform destroy
bash -c "cd infra && terraform destroy"
echo $(terraform destroy)
if true; then terraform destroy; fi
aws rds delete-db-cluster --db-cluster-identifier x
aws --profile prod --region sa-east-1 rds delete-db-cluster --db-cluster-identifier x
aws s3 rm s3://bucket --recursive
aws s3 rb s3://bucket --force
aws s3 sync dist s3://bucket --delete
aws s3api delete-object --bucket b --key k
aws cloudformation delete-stack --stack-name s
aws cognito-idp admin-delete-user --user-pool-id p --username u
aws ec2 terminate-instances --instance-ids i-1
aws kms schedule-key-deletion --key-id k
aws sqs purge-queue --queue-url q
serverless remove --stage dev
npx serverless remove
npx serverless@3 remove
npm exec -- sls remove
sls rollback -t 1
cdk destroy
pulumi up --yes
kubectl -n prod delete deployment api
helm uninstall api -n prod
gcloud sql instances delete db
docker compose down -v
docker volume rm pgdata
gh repo delete owner/repo
supabase db reset
npm run prisma:migrate:prod -w shared
npm run -w shared prisma:migrate:prod
pnpm deploy:production
yarn run infra:destroy
npm run db:drop
dropdb grp
env rm -rf build
bash -c "rm -rf build"
'''.strip().splitlines()
ALLOW = r'''
terraform plan
terraform plan -destroy
terraform validate
terraform fmt -recursive
terraform init
terraform show plan.tfplan
terraform output -json
terraform state list
terraform workspace select dev
terraform destroy --help
aws sts get-caller-identity
aws s3 ls
aws s3 cp dist s3://bucket --recursive
aws s3 rm s3://bucket --recursive --dryrun
aws rds describe-db-clusters --query "DBClusters[?DeletionProtection]"
aws logs filter-log-events --log-group-name /aws/lambda/delete-user
aws lambda invoke --function-name delete-user out.json
aws rds delete-db-cluster help
serverless package
serverless deploy --stage dev
kubectl get pods
kubectl delete pod x --dry-run=client
docker compose up -d
docker compose down
docker volume ls
gh repo view
npm ci
npm test
npm run build
npm run build:prod
npm run db:migrate
npm run db:up
npm run build:lambda
npm install terraform-destroy
npx prisma migrate deploy
grep -rn "terraform destroy" docs/
echo "never run terraform destroy"
git commit -m "docs: explain terraform destroy; and why"
rg 'aws s3 rm' scripts
cat scripts/terraform-destroy.sh
# terraform destroy
'''.strip().splitlines()
CASES = [(c, True) for c in BLOCK] + [(c, False) for c in ALLOW] + [
    ("cd infra\nterraform destroy", True),
    ("cd build\nrm -rf out", True),
    ("terraform \\\n  destroy", True),
    ("cat > docs/ops.md <<'EOF'\nterraform destroy\nrm -rf /\nEOF", False),
    ("cat > a.md <<EOF\ntext\nEOF\nterraform destroy", True),
    ("terraform destroy 'unbalanced", True),
    ("bash <<'EOF'\ncd infra\nterraform destroy\nEOF", True),
    ("ssh host bash -s <<EOF\naws s3 rb s3://b\nEOF", True),
    ("", False),
]
bad = 0
for cmd, want in CASES:
    got = gg.is_destructive_bash(cmd)
    if got != want:
        bad += 1
        print(f"  FAIL  want={'block' if want else 'allow'} got={'block' if got else 'allow'}  {cmd!r}")
t = time.time(); gg.is_destructive_bash("cat <<EOF\n" + "a'b;" * 50000 + "\n"); dt = time.time() - t
if dt > 2:
    bad += 1; print(f"  FAIL  200 KB command took {dt:.1f}s")
print(f"test-gateguard-infra: {len(CASES) + 1 - bad}/{len(CASES) + 1} ok")
sys.exit(1 if bad else 0)
PY
