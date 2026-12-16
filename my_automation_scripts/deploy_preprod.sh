#!/usr/bin/env bash
# Deploy the pre-prod environment. Usage: deploy_preprod.sh [project-dir]
set -euo pipefail
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deploy.sh" pre-prod "$@"
