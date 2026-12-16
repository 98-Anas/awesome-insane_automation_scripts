#!/bin/bash
# Stop at the first failed step so a failed init, validate or plan never
# leads to an apply.
set -euo pipefail
WORK_DIR="/home/zonzo/workindir"
# Ask for project directory and read it into Work Directory
read -r -p "Enter project directory path [/home/zonzo/workindir/yourprojectname]: " input # reads project directory name and pass it PROJECT_DIR
PROJECT_DIR="${input:-$WORK_DIR/}"
ENV_DIR="$PROJECT_DIR/environments/pre-prod"

cd "$ENV_DIR" || { echo "Directory not found: $ENV_DIR" >&2; exit 1; }

echo "Initializing Terraform..."
terraform init -backend-config=backend.conf

echo "Validating configuration..."
terraform validate

echo "Planning deployment..."
terraform plan -out=tfplan

read -r -p "Apply changes to pre-prod? (y/n) " confirm
if [[ "$confirm" =~ ^[Yy]$ ]]; then
    terraform apply tfplan
else
    echo "Pre-prod deployment cancelled"
fi