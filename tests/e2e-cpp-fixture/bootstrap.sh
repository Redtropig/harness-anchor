#!/usr/bin/env bash
# bootstrap.sh — Create an isolated git repo from the e2e-cpp-fixture template.
#
# Copies the fixture into a temp directory, git-inits and makes an initial commit.
#
# Usage: bash tests/e2e-cpp-fixture/bootstrap.sh
#   Prints the temp directory path to stdout.
#
# Cleanup: the caller is responsible for removing the temp dir.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Create a temp directory with a meaningful prefix
TARGET=$(mktemp -d "${TMPDIR:-/tmp}/harness-anchor-e2e.XXXXXX")

# Copy fixture files (exclude bootstrap.sh and .DS_Store).
# dotglob is REQUIRED: the default glob '*' skips names beginning with '.',
# which would silently drop dotfiles the fixture ships (.clang-format,
# .clang-tidy) and make the CI E2E structural check fail. nullglob guards
# against a literal '*' if the directory were ever empty.
shopt -s dotglob nullglob
for f in "$SCRIPT_DIR"/*; do
    case "$(basename "$f")" in
        bootstrap.sh|.DS_Store) continue ;;
    esac
    cp -R "$f" "$TARGET/"
done
shopt -u dotglob nullglob

# Initialize git repo
cd "$TARGET" || exit 1
git init -q
git config user.email test@example.com
git config user.name test

git add -A
git commit -qm "initial fixture state" 2>/dev/null

# Make init.sh executable
chmod +x init.sh 2>/dev/null || true

# Print the path for the caller
printf '%s\n' "$TARGET"
