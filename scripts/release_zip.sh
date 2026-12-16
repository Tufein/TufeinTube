#!/usr/bin/env bash
# Builds a reproducible source zip of the committed tree for a TufeinTube release.
#
# Usage:
#   scripts/release_zip.sh [version]
#
# Output: releases/TufeinTube-<version>.zip (override with ZIP_OUT).
# The archive is created from HEAD via `git archive`, which fixes entry order,
# timestamps and permissions and automatically excludes untracked/ignored files
# (.git, Secrets.xcconfig, GoogleService-Info.plist, .build, DerivedData, ...).
# The script then verifies the archive with `unzip -t` (testzip) and rejects any
# forbidden secret/build paths.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

version="${1:-${VERSION:-}}"
if [ -z "$version" ]; then
    version="$(git describe --tags --always --dirty 2>/dev/null || echo dev)"
fi

out="${ZIP_OUT:-$root/releases/TufeinTube-${version}.zip}"
mkdir -p "$(dirname "$out")"
rm -f "$out"

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "warning: tracked working-tree changes are not included; zipping HEAD only" >&2
fi

git archive --format=zip --prefix="TufeinTube-${version}/" -o "$out" HEAD

echo "Verifying archive contents..."
listing="$(unzip -Z1 "$out")"
forbidden='(^|/)(\.git|\.build|DerivedData)(/|$)|(^|/)Secrets\.xcconfig$|(^|/)GoogleService-Info\.plist$'
if printf '%s\n' "$listing" | grep -Eq "$forbidden"; then
    echo "error: archive contains forbidden path(s):" >&2
    printf '%s\n' "$listing" | grep -E "$forbidden" >&2
    rm -f "$out"
    exit 1
fi

unzip -tq "$out"
echo "Reproducible release zip ready: $out"
