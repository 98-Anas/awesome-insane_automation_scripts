#!/usr/bin/env bash
# Generate the pre-prod environment and the shared networking and compute
# modules for a project made by set_terraform_env.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"
# shellcheck source=tf_modules.sh
source "$SCRIPT_DIR/tf_modules.sh"

generator_main pre-prod "$@"

write_networking_module
write_compute_module
write_env_common pre-prod

write_file "$PROJECT_DIR/environments/pre-prod/main.tf" <<'TF'
module "networking" {
  source      = "../../modules/networking"
  prefix      = "poc-pre-prod"
  environment = "pre-prod"
  vpc_cidr    = var.vpc_cidr
}

module "compute" {
  source          = "../../modules/compute"
  prefix          = "poc-pre-prod"
  environment     = "pre-prod"
  vpc_id          = module.networking.vpc_id
  subnet_ids      = module.networking.public_subnet_ids
  ssh_cidr_blocks = var.ssh_cidr_blocks
}
TF

write_file "$PROJECT_DIR/environments/pre-prod/outputs.tf" <<'TF'
output "vpc_id" {
  description = "ID of the created VPC"
  value       = module.networking.vpc_id
}

output "instance_public_ips" {
  description = "Public IPs of the EC2 instances"
  value       = module.compute.instance_public_ips
}

output "public_subnet_ids" {
  description = "IDs of public subnets"
  value       = module.networking.public_subnet_ids
}
TF

write_file "$PROJECT_DIR/environments/pre-prod/terraform.tfvars" <<'TF'
aws_region = "us-east-1"
vpc_cidr   = "10.0.0.0/16"

# Add your own network to reach the instances over SSH, e.g. ["203.0.113.10/32"].
ssh_cidr_blocks = []
TF

write_file "$PROJECT_DIR/environments/pre-prod/backend.conf" <<'TF'
bucket       = "terraform-state-poc-pre-prod"
key          = "terraform.tfstate"
region       = "us-east-1"
encrypt      = true
use_lockfile = true
TF

echo "✅ Pre-production templates generated in $PROJECT_DIR"
