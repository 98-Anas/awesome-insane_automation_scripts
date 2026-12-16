#!/usr/bin/env bash
# Generate the prod environment (two instances across two subnets, VPC flow
# logs) and the shared modules for a project made by set_terraform_env.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"
# shellcheck source=tf_modules.sh
source "$SCRIPT_DIR/tf_modules.sh"

generator_main prod "$@"

write_networking_module
write_compute_module
write_logging_module
write_env_common prod

write_file "$PROJECT_DIR/environments/prod/main.tf" <<'TF'
module "networking" {
  source              = "../../modules/networking"
  prefix              = "poc-prod"
  environment         = "prod"
  vpc_cidr            = var.vpc_cidr
  public_subnet_count = 2
}

module "compute" {
  source          = "../../modules/compute"
  prefix          = "poc-prod"
  environment     = "prod"
  instance_count  = 2
  vpc_id          = module.networking.vpc_id
  subnet_ids      = module.networking.public_subnet_ids
  ssh_cidr_blocks = var.ssh_cidr_blocks
}

module "logging" {
  source      = "../../modules/logging"
  prefix      = "poc-prod"
  environment = "prod"
  vpc_id      = module.networking.vpc_id
}
TF

write_file "$PROJECT_DIR/environments/prod/outputs.tf" <<'TF'
output "vpc_id" {
  description = "ID of the created VPC"
  value       = module.networking.vpc_id
}

output "instance_public_ips" {
  description = "Public IPs of the EC2 instances"
  value       = module.compute.instance_public_ips
}

output "instance_private_ips" {
  description = "Private IPs of the EC2 instances"
  value       = module.compute.instance_private_ips
}

output "flow_logs_bucket" {
  description = "ARN of the flow logs bucket"
  value       = module.logging.s3_bucket_arn
}
TF

write_file "$PROJECT_DIR/environments/prod/terraform.tfvars" <<'TF'
aws_region = "us-east-1"
vpc_cidr   = "10.1.0.0/16"

# Add your own network to reach the instances over SSH, e.g. ["203.0.113.10/32"].
ssh_cidr_blocks = []
TF

# use_lockfile keeps the state lock in S3, so no DynamoDB table is needed.
write_file "$PROJECT_DIR/environments/prod/backend.conf" <<'TF'
bucket       = "terraform-state-poc-prod"
key          = "terraform.tfstate"
region       = "us-east-1"
encrypt      = true
use_lockfile = true
TF

echo "✅ Production templates generated in $PROJECT_DIR"
