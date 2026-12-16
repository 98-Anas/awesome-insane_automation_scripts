#!/usr/bin/env bash
# Run terraform init, validate and plan for one environment, then apply the
# saved plan after confirmation.
set -euo pipefail

usage() {
    cat <<USAGE
Usage: $(basename "$0") <pre-prod|prod> [project-dir]

Deploys environments/<env> of a generated project with Terraform.
project-dir is a name under \$WORK_DIR (now: ${WORK_DIR:-\$HOME/workindir}) or a path;
you are asked for it when it is left out.
USAGE
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    pre-prod|prod) ENV_NAME="$1" ;;
    *) usage >&2; exit 2 ;;
esac

require_cmd terraform
resolve_project_dir "${2:-}"
ENV_DIR="$PROJECT_DIR/environments/$ENV_NAME"
[ -d "$ENV_DIR" ] || die "environment directory not found: $ENV_DIR (generate it first)"
[ -f "$ENV_DIR/backend.conf" ] || die "backend.conf not found in $ENV_DIR"
cd "$ENV_DIR"

echo "Initializing Terraform..."
terraform init -input=false -backend-config=backend.conf

echo "Validating configuration..."
terraform validate

echo "Planning deployment..."
terraform plan -input=false -out=tfplan

if confirm "Apply changes to $ENV_NAME?"; then
    terraform apply -input=false tfplan
else
    echo "$ENV_NAME deployment cancelled"
fi
