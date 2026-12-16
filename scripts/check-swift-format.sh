#!/usr/bin/env bash
# Runs swift-format lint --strict on Swift files changed in this branch/PR plus
# uncommitted/untracked files. Existing legacy files outside the change set are
# not reformatted en masse; new or modified files must be formatted.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

add_changed() {
    local rev="$1"
    git diff -z --name-only --diff-filter=ACMR "$rev" -- '*.swift' 2>/dev/null | while IFS= read -r -d '' f; do
        [ -f "$f" ] && printf '%s\n' "$f"
    done >> "$tmp"
}

base=""
if [ -n "${GITHUB_BASE_REF:-}" ]; then
    git fetch --no-tags --depth=1 origin "$GITHUB_BASE_REF" >/dev/null 2>&1 || true
    if git rev-parse --verify --quiet "origin/$GITHUB_BASE_REF" >/dev/null 2>&1; then
        base="origin/$GITHUB_BASE_REF"
    fi
elif git rev-parse --verify --quiet origin/main >/dev/null 2>&1; then
    base="origin/main"
fi
if [ -n "$base" ]; then
    merge="$(git merge-base "$base" HEAD 2>/dev/null || true)"
    [ -n "$merge" ] && add_changed "$merge..HEAD"
fi
if git rev-parse --verify --quiet HEAD~1 >/dev/null 2>&1; then
    add_changed "HEAD~1..HEAD"
fi
# Staged/unstaged modifications and untracked files (excluding deleted ones).
git diff -z --name-only --diff-filter=ACMR HEAD -- '*.swift' 2>/dev/null | while IFS= read -r -d '' f; do
    [ -f "$f" ] && printf '%s\n' "$f"
done >> "$tmp"
git ls-files -z --others --exclude-standard -- '*.swift' | while IFS= read -r -d '' f; do
    [ -f "$f" ] && printf '%s\n' "$f"
done >> "$tmp"

sort -u -o "$tmp" "$tmp"
if [ ! -s "$tmp" ]; then
    echo "ok: no changed Swift files to format-check"
    exit 0
fi

echo "Format-checking changed Swift files:"
cat "$tmp"
args=()
while IFS= read -r f; do
    args+=("$f")
done < "$tmp"
xcrun swift-format lint --strict --configuration "$root/.swift-format" "${args[@]}"
echo "ok: changed Swift files are formatted"
