#!/usr/bin/env bash
# Deploy the prod environment. Usage: deploy_prod.sh [project-dir]
set -euo pipefail
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deploy.sh" prod "$@"
