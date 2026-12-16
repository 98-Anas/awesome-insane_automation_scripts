#!/usr/bin/env bash
# Create a project under WORK_DIR (by cloning a repo or making a new
# directory) and copy the AWS Landing Zone template structure into it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"
TEMPLATE_DIR="$SCRIPT_DIR/template"

usage() {
    cat <<USAGE
Usage: $(basename "$0") [-r repo-url | -n project-name]

  -r URL    clone URL into \$WORK_DIR/<repo name> and add the template
  -n NAME   create \$WORK_DIR/NAME and add the template
  -h        show this help

With no option you are asked for a repo URL, then for a name.
\$WORK_DIR is now: $WORK_DIR
USAGE
}

REPO_URL=""
DIR_NAME=""
while getopts ":r:n:h" opt; do
    case "$opt" in
        r) REPO_URL="$OPTARG" ;;
        n) DIR_NAME="$OPTARG" ;;
        h) usage; exit 0 ;;
        :) die "-$OPTARG needs a value (see -h)" ;;
        *) die "unknown option: -$OPTARG (see -h)" ;;
    esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || die "unexpected argument: $1 (see -h)"
[ -z "$REPO_URL" ] || [ -z "$DIR_NAME" ] || die "use -r or -n, not both"

if [ ! -d "$TEMPLATE_DIR" ]; then
    echo "Template not found at $TEMPLATE_DIR, creating it first."
    "$SCRIPT_DIR/generate_terraform_template.sh"
fi

mkdir -p "$WORK_DIR"

if [ -z "$REPO_URL" ] && [ -z "$DIR_NAME" ]; then
    read -r -p "Enter Git repository URL to clone (leave empty to skip): " REPO_URL
fi

if [ -n "$REPO_URL" ]; then
    require_cmd git
    case "$REPO_URL" in -*) die "invalid repository URL: $REPO_URL" ;; esac
    REPO_NAME="$(basename "$REPO_URL" .git)"
    valid_project_name "$REPO_NAME" || die "can't tell a project name from: $REPO_URL"
    PROJECT_DIR="$WORK_DIR/$REPO_NAME"
    [ ! -e "$PROJECT_DIR" ] || die "$PROJECT_DIR already exists"

    echo "Cloning repository into: $PROJECT_DIR"
    git clone -- "$REPO_URL" "$PROJECT_DIR" || die "failed to clone $REPO_URL"
    echo "✅ Repository cloned successfully."
else
    if [ -z "$DIR_NAME" ]; then
        read -r -p "Enter project directory name (e.g. yourprojectname): " DIR_NAME
    fi
    valid_project_name "$DIR_NAME" \
        || die "project name must be one folder name: letters, digits, '.', '-' or '_'"
    PROJECT_DIR="$WORK_DIR/$DIR_NAME"

    echo "Creating project directory at: $PROJECT_DIR"
    mkdir -p "$PROJECT_DIR"
fi

echo "📁 Copying AWS Landing Zone template structure..."
echo "📌 From: $TEMPLATE_DIR"
echo "📌 To: $PROJECT_DIR"
# Existing files in the project are kept.
if command -v rsync >/dev/null 2>&1; then
    rsync -a --ignore-existing "$TEMPLATE_DIR/" "$PROJECT_DIR/"
else
    echo "⚠️ rsync not found, copying with cp instead"
    (cd "$TEMPLATE_DIR" && find . -type d) | while IFS= read -r d; do
        mkdir -p "$PROJECT_DIR/$d"
    done
    (cd "$TEMPLATE_DIR" && find . -type f) | while IFS= read -r f; do
        [ -e "$PROJECT_DIR/$f" ] || cp -p "$TEMPLATE_DIR/$f" "$PROJECT_DIR/$f"
    done
fi

if [ -z "$REPO_URL" ] && [ ! -d "$PROJECT_DIR/.git" ] && command -v git >/dev/null 2>&1; then
    git -C "$PROJECT_DIR" init -q
    echo "✅ Initialized new Git repository"
fi

echo "✅ Project structure created successfully at $PROJECT_DIR"
