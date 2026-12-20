#!/usr/bin/env bash
# Builds a reproducible UNSIGNED .ipa for AltStore sideloading.
#
# Usage:
#   scripts/build_altstore_ipa.sh [expected-version]
#
# Output: releases/TufeinTube-<version>.ipa (override with IPA_OUT), where
# <version> is CFBundleShortVersionString read from the BUILT app's Info.plist
# (never hardcoded). If [expected-version] is given it must match that value.
#
# How the unsigned build is achieved (no project-file edits):
#   xcodebuild archive -scheme SmartTube -configuration Release
#     -destination 'generic/platform=iOS'
#     CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""
# With code signing disallowed for the archive, no developer identity or
# provisioning profile is involved: the app's and extensions' own binaries
# come out of the archive with no LC_CODE_SIGNATURE at all (verified on
# Xcode 27.3). Vendored frameworks can still ship pre-signed (GoogleCast's
# binary carries the vendor's ad-hoc signature), so after archiving the
# script removes any signature it finds with `codesign --remove-signature`
# (main executable, PlugIns/*.appex executables, Frameworks/*.framework
# binaries, *.dylibs), strips any _CodeSignature directories /
# embedded.mobileprovision files recursively, and verifies `codesign -dv`
# on the app reports "not signed at all". It then packages the .app as
# Payload/SmartTube.app (PlugIns/ + Frameworks/ included). AltStore
# re-signs the result with the user's Apple ID; `codesign --verify` is
# therefore intentionally NOT required.
#
# SmartTubeApp/AltStore/ExportOptions.plist records the manual
# (-exportArchive, signingStyle=manual, empty team/certificate) settings.
# That path is NOT used here: on Xcode 27.3 `-exportArchive` rejects an
# empty teamID outright, and a dummy teamID makes it demand an
# "iOS Development" certificate -- there is no supported unsigned export.
# Packaging the unsigned archive product directly is the verified route.
#
# Determinism: zip entries are written in LC_ALL=C sorted path order with
# -X (no uid/gid/extra attributes) and symlink targets preserved (-y);
# staged file mtimes are normalised to 1980-01-01. Mach-O contents produced
# by the compiler can still vary between builds, so treat the printed
# sha256 as "this build's hash", not a cross-machine constant.
#
# The archive is rejected if it would contain secret/build paths (same
# spirit as scripts/release_zip.sh): Secrets.xcconfig, .git, .build,
# DerivedData, _CodeSignature and embedded.mobileprovision. Note that
# GoogleService-Info.plist is a bundled *client* config that every built
# .app carries (the .example placeholder on a fresh checkout); it is not a
# build secret and is allowed here, unlike in the source zip.
#
# Environment:
#   IPA_OUT                   output path (default releases/TufeinTube-<v>.ipa)
#   ALTSTORE_IPA_TMPDIR       parent of the default scratch dir (default: $TMPDIR)
#   ALTSTORE_IPA_WORK_DIR     scratch dir (default: $TMPDIR/tufeintube-altstore-ipa,
#                             cleaned at start; removed on success unless kept)
#   ALTSTORE_IPA_KEEP_WORK=1  keep the scratch dir (archive + logs) on success
#
# Inputs required in the checkout (gitignored, as for every build):
#   SmartTubeApp/SmartTubeApp/GoogleService-Info.plist
#     (copy GoogleService-Info.plist.example if missing; see README.md)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

expected_version="${1:-}"
expected_bundle_id="com.tufein.tube.app"
out_tmp=""

fail() {
    echo "error: $1" >&2
    [ -n "$out_tmp" ] && rm -f "$out_tmp"
    exit 1
}

# --- scratch space (temp-override convention, as in the justfile) ----------
tmp_root="${ALTSTORE_IPA_TMPDIR:-${TMPDIR:-/tmp}}"
tmp_root="${tmp_root%/}"
work="${ALTSTORE_IPA_WORK_DIR:-$tmp_root/tufeintube-altstore-ipa}"
case "$work" in
    ""|"/"|"$root")
        echo "error: refusing unsafe work dir: '$work'" >&2
        exit 1
        ;;
esac
derived_data="$work/DerivedData"
archive_path="$work/SmartTube.xcarchive"
log="$work/logs/archive.log"

if [ ! -f "$root/SmartTubeApp/SmartTubeApp/GoogleService-Info.plist" ]; then
    echo "error: SmartTubeApp/SmartTubeApp/GoogleService-Info.plist is missing." >&2
    echo "copy the placeholder from the repo root:" >&2
    echo "  cp SmartTubeApp/SmartTubeApp/GoogleService-Info.plist.example \\" >&2
    echo "     SmartTubeApp/SmartTubeApp/GoogleService-Info.plist" >&2
    exit 1
fi

if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    echo "warning: tracked working-tree changes are included in this build" >&2
fi

echo "Cleaning work dir: $work"
rm -rf "$work"
mkdir -p "$work/logs" "$work/Payload"

# --- unsigned device archive -------------------------------------------------
echo "Archiving SmartTube (Release, generic iOS, code signing disabled)..."
if ! /usr/bin/xcodebuild archive \
        -workspace "$root/SmartTube.xcworkspace" \
        -scheme SmartTube \
        -configuration Release \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$derived_data" \
        -archivePath "$archive_path" \
        CODE_SIGNING_ALLOWED=NO \
        CODE_SIGN_IDENTITY="" \
        DEVELOPMENT_TEAM="" \
        >"$log" 2>&1; then
    grep -E 'error:' "$log" | head -n 20 >&2 || true
    echo "error: archive failed; full log: $log" >&2
    exit 1
fi

app_src="$archive_path/Products/Applications/SmartTube.app"
if [ ! -d "$app_src" ]; then
    echo "error: archived app not found at $app_src" >&2
    ls -R "$archive_path/Products" >&2 || true
    exit 1
fi

# --- assemble Payload/, strip anything AltStore must not inherit ------------
echo "Assembling Payload/SmartTube.app ..."
# ditto preserves symlinks/structure of frameworks and bundles.
ditto "$app_src" "$work/Payload/SmartTube.app"
app="$work/Payload/SmartTube.app"

find "$app" -type d -name '_CodeSignature' -prune -exec rm -rf {} +
find "$app" -type f \( -name 'embedded.mobileprovision' -o -name '.DS_Store' \) -delete

# Remove linker/ad-hoc signatures from every executable (see header).
remove_signature() {
    if /usr/bin/codesign -dv "$1" >/dev/null 2>&1; then
        /usr/bin/codesign --remove-signature "$1" >/dev/null 2>&1 \
            || fail "codesign --remove-signature failed for $1"
    fi
}
bundle_executable() {
    # $1 = .app/.appex/.framework bundle; prints its CFBundleExecutable.
    /usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$1/Info.plist"
}
remove_signature "$app/$(bundle_executable "$app")"
for bundle in "$app"/PlugIns/*.appex "$app"/Frameworks/*.framework; do
    [ -d "$bundle" ] || continue
    remove_signature "$bundle/$(bundle_executable "$bundle")"
done
while IFS= read -r -d '' dylib; do
    remove_signature "$dylib"
done < <(find "$app" -type f -name '*.dylib' -print0)

# Normalise mtimes for a stable zip (DOS epoch); -h keeps symlinks as links.
find "$app" -exec touch -h -t 198001010000.00 {} +

# --- read identity/version from the built app --------------------------------
plist="$app/Info.plist"
if [ ! -f "$plist" ]; then
    echo "error: built app has no Info.plist: $plist" >&2
    exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
build_number="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")"

case "$version" in
    ''|*[!A-Za-z0-9._-]*)
        echo "error: unexpected CFBundleShortVersionString: '$version'" >&2
        exit 1
        ;;
esac
if [ "$bundle_id" != "$expected_bundle_id" ]; then
    echo "error: bundle ID is '$bundle_id', expected '$expected_bundle_id'" >&2
    exit 1
fi
if [ -n "$expected_version" ] && [ "$expected_version" != "$version" ]; then
    echo "error: built version '$version' != expected version '$expected_version'" >&2
    exit 1
fi

# --- structure + unsigned verification (staged app) --------------------------
# codesign -dv must FAIL on a genuinely unsigned app ("not signed at all").
if /usr/bin/codesign -dv "$app" >/dev/null 2>&1; then
    fail "app is signed (codesign -dv succeeded); expected an unsigned archive product"
fi

for appex in SmartTubeShareExtension.appex SafariExtension.appex SmartTubeDownloadWidget.appex; do
    [ -d "$app/PlugIns/$appex" ] || fail "missing PlugIns/$appex in built app"
done
[ -d "$app/Frameworks/GoogleCast.framework" ] \
    || fail "missing Frameworks/GoogleCast.framework in built app"

# --- zip deterministically-enough --------------------------------------------
out="${IPA_OUT:-$root/releases/TufeinTube-${version}.ipa}"
mkdir -p "$(dirname "$out")"
out_tmp="$work/TufeinTube-${version}.ipa"
rm -f "$out_tmp"

echo "Zipping $out ..."
(
    cd "$work"
    find Payload | LC_ALL=C sort | /usr/bin/zip -X -y -q "$out_tmp" -@
)

# --- verify the finished .ipa --------------------------------------------------
echo "Verifying archive contents..."
listing="$(unzip -Z1 "$out_tmp")"
forbidden='(^|/)(\.git|\.build|DerivedData)(/|$)|(^|/)Secrets\.xcconfig$|(^|/)_CodeSignature(/|$)|(^|/)embedded\.mobileprovision$'
# Here-strings, not printf|grep pipelines: with pipefail, grep -q exiting
# early would SIGPIPE the writer and mask the real grep result.
if grep -Eq "$forbidden" <<<"$listing"; then
    echo "error: ipa contains forbidden path(s):" >&2
    grep -E "$forbidden" <<<"$listing" >&2
    fail "forbidden paths in ipa (see above)"
fi
for required in \
    "Payload/SmartTube.app/Info.plist" \
    "Payload/SmartTube.app/PlugIns/SmartTubeShareExtension.appex/" \
    "Payload/SmartTube.app/PlugIns/SafariExtension.appex/" \
    "Payload/SmartTube.app/PlugIns/SmartTubeDownloadWidget.appex/" \
    "Payload/SmartTube.app/Frameworks/GoogleCast.framework/"; do
    grep -Fq "$required" <<<"$listing" \
        || fail "ipa is missing $required"
done
unzip -tq "$out_tmp" >/dev/null

# Version/bundle-ID proof from the zip itself, not just the staging dir.
unzip -p "$out_tmp" Payload/SmartTube.app/Info.plist >"$work/verify-Info.plist"
zip_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$work/verify-Info.plist")"
zip_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$work/verify-Info.plist")"
zip_bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$work/verify-Info.plist")"
[ "$zip_version" = "$version" ] && [ "$zip_build" = "$build_number" ] && [ "$zip_bundle_id" = "$bundle_id" ] \
    || fail "Info.plist inside ipa ($zip_version/$zip_build/$zip_bundle_id) != staged app ($version/$build_number/$bundle_id)"

mv -f "$out_tmp" "$out"
out_tmp="" # published; fail() must not delete it after this point

size="$(stat -f %z "$out")"
sha256="$(shasum -a 256 "$out" | awk '{print $1}')"

echo "Unsigned AltStore IPA ready: $out"
echo "version: $version"
echo "build: $build_number"
echo "bundle_id: $bundle_id"
echo "size_bytes: $size"
echo "sha256: $sha256"
echo "work_dir: $work"

if [ "${ALTSTORE_IPA_KEEP_WORK:-0}" != "1" ]; then
    rm -rf "$work"
fi
