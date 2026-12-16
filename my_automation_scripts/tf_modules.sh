# shellcheck shell=bash
# Writers for the Terraform modules shared by pre-prod and prod. Both
# generators write the same modules, so generating one environment never
# changes the other one's modules. Needs common.sh and PROJECT_DIR.

write_networking_module() {
    write_file "$PROJECT_DIR/modules/networking/main.tf" <<'TF'
data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name        = "${var.prefix}-vpc"
    Environment = var.environment
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.prefix}-igw"
  }
}

resource "aws_subnet" "public" {
  count                   = var.public_subnet_count
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index % length(data.aws_availability_zones.available.names)]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.prefix}-public-subnet-${count.index + 1}"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "${var.prefix}-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  count          = var.public_subnet_count
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}
TF

    write_file "$PROJECT_DIR/modules/networking/variables.tf" <<'TF'
variable "vpc_cidr" {
  description = "CIDR block for VPC"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "prefix" {
  description = "Resource naming prefix"
  type        = string
}

variable "public_subnet_count" {
  description = "Number of public subnets, spread across availability zones"
  type        = number
  default     = 1

  validation {
    condition     = var.public_subnet_count >= 1
    error_message = "public_subnet_count must be at least 1."
  }
}
TF

    write_file "$PROJECT_DIR/modules/networking/outputs.tf" <<'TF'
output "vpc_id" {
  description = "ID of the created VPC"
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "IDs of public subnets"
  value       = aws_subnet.public[*].id
}

output "route_table_id" {
  description = "ID of public route table"
  value       = aws_route_table.public.id
}
TF
}

write_compute_module() {
    write_file "$PROJECT_DIR/modules/compute/main.tf" <<'TF'
# Ubuntu 24.04 LTS from Canonical's own account.
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_security_group" "instance" {
  name        = "${var.prefix}-instance-sg"
  description = "SSH from trusted networks only"
  vpc_id      = var.vpc_id

  # No SSH rule at all unless ssh_cidr_blocks lists trusted networks.
  dynamic "ingress" {
    for_each = length(var.ssh_cidr_blocks) > 0 ? [1] : []
    content {
      description = "SSH"
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = var.ssh_cidr_blocks
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.prefix}-instance-sg"
  }
}

resource "aws_instance" "web" {
  count                  = var.instance_count
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_ids[count.index % length(var.subnet_ids)]
  vpc_security_group_ids = [aws_security_group.instance.id]

  # Require IMDSv2 session tokens for the instance metadata service.
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  root_block_device {
    encrypted = true
  }

  tags = {
    Name        = "${var.prefix}-instance-${count.index + 1}"
    Environment = var.environment
  }
}
TF

    write_file "$PROJECT_DIR/modules/compute/variables.tf" <<'TF'
variable "vpc_id" {
  description = "VPC ID for instances"
  type        = string
}

variable "subnet_ids" {
  description = "Subnet IDs for instances; instances are spread across them"
  type        = list(string)
}

variable "prefix" {
  description = "Resource naming prefix"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "instance_count" {
  description = "Number of EC2 instances"
  type        = number
  default     = 1
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.micro"
}

variable "ssh_cidr_blocks" {
  description = "Networks allowed to reach SSH, e.g. [\"203.0.113.10/32\"]. Empty means no SSH rule."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.ssh_cidr_blocks, "0.0.0.0/0") && !contains(var.ssh_cidr_blocks, "::/0")
    error_message = "Do not open SSH to the whole internet; list trusted networks instead."
  }
}
TF

    write_file "$PROJECT_DIR/modules/compute/outputs.tf" <<'TF'
output "instance_ids" {
  description = "IDs of the EC2 instances"
  value       = aws_instance.web[*].id
}

output "instance_public_ips" {
  description = "Public IPs of the EC2 instances"
  value       = aws_instance.web[*].public_ip
}

output "instance_private_ips" {
  description = "Private IPs of the EC2 instances"
  value       = aws_instance.web[*].private_ip
}

output "security_group_id" {
  description = "ID of the security group"
  value       = aws_security_group.instance.id
}
TF
}

write_logging_module() {
    write_file "$PROJECT_DIR/modules/logging/main.tf" <<'TF'
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "flow_logs" {
  bucket = "${var.prefix}-flow-logs-${data.aws_caller_identity.current.account_id}"

  tags = {
    Name        = "${var.prefix}-flow-logs"
    Environment = var.environment
  }
}

resource "aws_s3_bucket_ownership_controls" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "flow_logs" {
  bucket                  = aws_s3_bucket.flow_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_cloudwatch_log_group" "vpc_flow_logs" {
  name              = "${var.prefix}-vpc-flow-logs"
  retention_in_days = var.log_retention_days
}

# Flow logs need a role they can assume to write to CloudWatch Logs.
data "aws_iam_policy_document" "flow_logs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "${var.prefix}-vpc-flow-logs"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume.json
}

data "aws_iam_policy_document" "flow_logs_write" {
  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
    ]
    resources = [
      aws_cloudwatch_log_group.vpc_flow_logs.arn,
      "${aws_cloudwatch_log_group.vpc_flow_logs.arn}:*",
    ]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  name   = "write-flow-logs"
  role   = aws_iam_role.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs_write.json
}

resource "aws_flow_log" "s3" {
  log_destination      = aws_s3_bucket.flow_logs.arn
  log_destination_type = "s3"
  traffic_type         = "ALL"
  vpc_id               = var.vpc_id
}

resource "aws_flow_log" "cloudwatch" {
  log_destination      = aws_cloudwatch_log_group.vpc_flow_logs.arn
  log_destination_type = "cloud-watch-logs"
  iam_role_arn         = aws_iam_role.flow_logs.arn
  traffic_type         = "ALL"
  vpc_id               = var.vpc_id
}
TF

    write_file "$PROJECT_DIR/modules/logging/variables.tf" <<'TF'
variable "vpc_id" {
  description = "VPC ID for flow logs"
  type        = string
}

variable "prefix" {
  description = "Resource naming prefix"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "log_retention_days" {
  description = "Days to keep flow logs in CloudWatch Logs"
  type        = number
  default     = 90
}
TF

    write_file "$PROJECT_DIR/modules/logging/outputs.tf" <<'TF'
output "s3_bucket_arn" {
  description = "ARN of the flow logs S3 bucket"
  value       = aws_s3_bucket.flow_logs.arn
}

output "cloudwatch_log_group_name" {
  description = "Name of the CloudWatch log group"
  value       = aws_cloudwatch_log_group.vpc_flow_logs.name
}
TF
}

# write_env_common ENV -> providers.tf and variables.tf for an environment
write_env_common() {
    local env="$1"
    write_file "$PROJECT_DIR/environments/$env/providers.tf" <<'TF'
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
  }

  # Settings come from backend.conf: terraform init -backend-config=backend.conf
  backend "s3" {}
}

provider "aws" {
  region = var.aws_region
}
TF

    write_file "$PROJECT_DIR/environments/$env/variables.tf" <<'TF'
variable "aws_region" {
  description = "AWS region for resources"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for VPC"
  type        = string
}

variable "ssh_cidr_blocks" {
  description = "Networks allowed to reach SSH on the instances. Empty means no SSH."
  type        = list(string)
  default     = []
}
TF
}

# generator_main ENV ARGS... -> shared argument handling for the generators
generator_main() {
    local env="$1" force=0 dir=""
    shift
    while [ $# -gt 0 ]; do
        case "$1" in
            -h|--help)
                cat <<USAGE
Usage: $(basename "$0") [-f|--force] [project-dir]

Writes the Terraform modules and environments/$env into a project made by
set_terraform_env.sh. project-dir is a name under \$WORK_DIR (now: $WORK_DIR)
or a path; you are asked for it when it is left out. Existing files for
$env are only overwritten after you confirm, or with --force.
USAGE
                exit 0 ;;
            -f|--force) force=1 ;;
            -*) die "unknown option: $1 (see --help)" ;;
            *) [ -z "$dir" ] || die "only one project directory is allowed"; dir="$1" ;;
        esac
        shift
    done

    resolve_project_dir "$dir"
    if [ "$force" -ne 1 ] && [ -s "$PROJECT_DIR/environments/$env/main.tf" ]; then
        confirm "environments/$env already has Terraform files in $PROJECT_DIR. Overwrite them and the shared modules?" \
            || die "nothing was changed"
    fi
    echo "Generating $env templates in $PROJECT_DIR"
}
