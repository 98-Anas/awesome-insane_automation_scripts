#!/usr/bin/env bash
# Smoke test: build a throwaway project with the scripts, generate both
# environments, and check that Terraform accepts the result. Nothing is
# deployed: init runs with -backend=false and no AWS credentials are needed.
# Needs bash, git, terraform and network access to download the AWS provider.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

# Work on a copy so the test never writes into the repository.
cp -R "$REPO_DIR/my_automation_scripts" "$TMP/scripts"
rm -rf -- "$TMP/scripts/template"
export WORK_DIR="$TMP/work"

"$TMP/scripts/set_terraform_env.sh" -n smoke >/dev/null
"$TMP/scripts/generate_pre-prod_templates.sh" smoke >/dev/null
"$TMP/scripts/generate_prod_templates.sh" smoke >/dev/null

# A second run must not overwrite without --force (stdin gives no answer).
if "$TMP/scripts/generate_prod_templates.sh" smoke </dev/null >/dev/null 2>&1; then
    echo "FAIL: generator overwrote files without confirmation" >&2
    exit 1
fi
"$TMP/scripts/generate_prod_templates.sh" --force smoke >/dev/null

# Bad input must be refused.
if "$TMP/scripts/set_terraform_env.sh" -n "../escape" >/dev/null 2>&1; then
    echo "FAIL: set_terraform_env.sh accepted a path as a project name" >&2
    exit 1
fi

PROJECT="$WORK_DIR/smoke"
terraform -chdir="$PROJECT" fmt -check -recursive
for env in pre-prod prod; do
    terraform -chdir="$PROJECT/environments/$env" init -input=false -backend=false >/dev/null
    terraform -chdir="$PROJECT/environments/$env" validate
done

echo "✅ smoke test passed"
