# shellcheck shell=bash
# Shared helpers for the automation scripts. Source this file; don't run it.

# Base directory for projects. Override it with the WORK_DIR environment variable.
WORK_DIR="${WORK_DIR:-$HOME/workindir}"

die() {
    echo "❌ Error: $*" >&2
    exit 1
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "'$1' is not installed or not on PATH"
}

# confirm "Question?" -> succeeds only on y or yes (any case)
confirm() {
    local answer
    read -r -p "$1 (y/n) " answer || return 1
    [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

# A project name is one directory level: letters, digits, dot, dash, underscore.
valid_project_name() {
    [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# resolve_project_dir [path-or-name]
# Sets PROJECT_DIR to an existing directory. A bare name is looked up under
# WORK_DIR; with no argument the user is asked for one.
resolve_project_dir() {
    local input="${1:-}"
    if [ -z "$input" ]; then
        read -r -p "Enter project directory (name under $WORK_DIR, or a path): " input
    fi
    [ -n "$input" ] || die "a project directory is required"
    case "$input" in
        \~/*) input="$HOME/${input#\~/}" ;;
        */*) ;;
        *) input="$WORK_DIR/$input" ;;
    esac
    [ -d "$input" ] || die "project directory not found: $input"
    PROJECT_DIR="$(cd "$input" && pwd)"
}

# write_file PATH  (content on stdin) -> creates parent directories first
write_file() {
    mkdir -p "$(dirname "$1")"
    cat > "$1"
    echo "  wrote ${1#"$PROJECT_DIR"/}"
}
