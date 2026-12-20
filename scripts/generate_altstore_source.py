#!/usr/bin/env python3
"""Generate the TufeinTube AltStore source (``altstore/source.json``).

Users add this one URL in AltStore (Browse -> Sources -> +):

    https://raw.githubusercontent.com/Tufein/TufeinTube/main/altstore/source.json

AltStore then offers TufeinTube updates whenever the source is refreshed.

Schema (verified 2026-12-20, do not invent fields beyond these sources)
------------------------------------------------------------------------
- Official "Make a Source" documentation:
  https://faq.altstore.io/developers/make-a-source
  (source keys, ``apps``, ``versions[]``, ``appPermissions``, allowed
  ``category`` values, ISO 8601 ``date`` examples).
- AltStore source code, ``main`` branch (the actual Decodable models):
  * AltStoreCore/Model/Source.swift
    https://github.com/altstoreio/AltStore/blob/main/AltStoreCore/Model/Source.swift
    Required source key: ``name``. Optional: ``subtitle``, ``description``,
    ``iconURL``, ``headerURL``, ``website``, ``tintColor``, ``patreonURL``,
    ``featuredApps``, ``news``, ``userInfo``. There is NO ``identifier`` JSON
    key: the source identifier is derived from the source URL itself
    (``Source.sourceID(from:)``), so this script never emits one.
  * AltStoreCore/Model/StoreApp.swift
    https://github.com/altstoreio/AltStore/blob/main/AltStoreCore/Model/StoreApp.swift
    Required app keys: ``name``, ``bundleIdentifier``, ``developerName``,
    ``localizedDescription``, ``iconURL``. Optional: ``subtitle``,
    ``tintColor``, ``category``, ``screenshots``, ``appPermissions``,
    ``marketplaceID`` (PAL/notarized apps only; must be ABSENT for classic
    sideloaded apps), ``beta``, ``patreon``.
  * AltStoreCore/Model/AppVersion.swift
    https://github.com/altstoreio/AltStore/blob/main/AltStoreCore/Model/AppVersion.swift
    Required version keys: ``version``, ``date``, ``downloadURL``, ``size``.
    Optional: ``buildVersion``, ``localizedDescription``, ``sha256``,
    ``minOSVersion``, ``maxOSVersion``.
  * AltStoreCore/Model/AppPermission.swift
    https://github.com/altstoreio/AltStore/blob/main/AltStoreCore/Model/AppPermission.swift
    ``appPermissions`` = ``{"entitlements": [String],
    "privacy": {"NS...UsageDescription": "text"}}``. AltStore checks these
    against the downloaded IPA, and every ``privacy`` entry must have a
    usage description (FetchSourceOperation.verify).
  * AltStore/Operations/FetchSourceOperation.swift
    https://github.com/altstoreio/AltStore/blob/main/AltStore/Operations/FetchSourceOperation.swift
    Dates are decoded as ISO 8601 either with full time + time zone
    (``2026-12-20T00:00:00+00:00``) or date-only (``2026-12-20``).
- Cross-checked against the live official AltStore source JSON:
  https://apps.altstore.io/
  (confirms the nested ``versions[]`` shape with ``sha256``/``minOSVersion``
  and offset-style dates).

Format decision: emit the current nested ``versions[]`` format only. The
legacy flat app-level keys (``version``/``versionDate``/``versionDescription``/
``downloadURL``/``size``) still decode as a fallback in StoreApp.swift but
cannot carry ``sha256``, ``buildVersion`` or ``minOSVersion``, so they are
intentionally not emitted. Background modes (e.g. ``audio``) are not a
source.json field; AltStore derives them from the IPA's Info.plist.
Optional schema fields this script deliberately omits: ``screenshots``,
``news``, ``featuredApps``, ``headerURL``, ``patreonURL``, ``nsfw``,
``fediUsername``, ``maxOSVersion``.

Regeneration at release time (integrator, after the IPA is published as a
GitHub release asset with the download URL below):

    python3 scripts/generate_altstore_source.py \
      --ipa path/to/TufeinTube-4.0.0.ipa \
      --version 4.0.0 --build-version 36 \
      --date 2026-12-20 \
      --version-description "What's new in 4.0.0 ..." \
      --output altstore/source.json

The committed ``altstore/source.json`` is a template generated the same way
from a dummy IPA; its ``sha256`` is 64 zeroes, ``size`` is 0 and its
``versionDescription`` says so. Regenerate it with a real IPA before
announcing the source URL. Python 3 standard library only; works from any
working directory (the default output is resolved relative to this script).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import re
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

# ---------------------------------------------------------------------------
# Constants (source-wide copy and defaults; override via flags where noted)
# ---------------------------------------------------------------------------

REPO_OWNER_REPO = "Tufein/TufeinTube"
DEFAULT_ICON_URL = (
    "https://raw.githubusercontent.com/Tufein/TufeinTube/main/"
    "SmartTubeApp/SmartTubeApp/Assets.xcassets/"
    "AppIcon-Midnight.appiconset/icon-1024.png"
)
DEFAULT_WEBSITE_URL = "https://github.com/Tufein/TufeinTube"
SOURCE_NAME = "TufeinTube"
SOURCE_SUBTITLE = "Native YouTube client for iPhone and iPad, sideloaded via AltStore."
DEFAULT_DEVELOPER_NAME = "Tufein"
APP_SUBTITLE = "A native YouTube client for iPhone and iPad."
APP_LOCALIZED_DESCRIPTION = (
    "TufeinTube is a native Swift/SwiftUI YouTube client for iPhone and iPad "
    "(iOS 17 and later), free software under the GPL-3.0 license. It is an "
    "independent project and is not affiliated with, endorsed by, or sponsored "
    "by YouTube or Google. Installed through AltStore with your own Apple ID; "
    "refresh the source in AltStore to receive updates."
)
# Theme-independent brand accent: DesignTokens.swift
# (semanticSurfaces.brandAccentOnMediaHex = 0x5EEBD4).
DEFAULT_TINT_COLOR = "#5EEBD4"
# Entitlements actually declared by the iOS targets:
# SmartTubeApp/SmartTubeApp/SmartTubeApp.entitlements (the Share, Safari and
# Download-widget extension entitlement files are empty dicts). AltStore does
# not require listing application-identifier / team-identifier. Override with
# repeatable --entitlement flags if the audit/release changes these.
DEFAULT_ENTITLEMENTS = (
    "com.apple.security.app-sandbox",
    "com.apple.security.network.client",
)
ALLOWED_CATEGORIES = (
    "developer",
    "entertainment",
    "games",
    "lifestyle",
    "other",
    "photo-video",
    "social",
    "utilities",
)

_DATE_ONLY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_ISO8601_RE = re.compile(
    r"^\d{4}-\d{2}-\d{2}"
    r"(?:T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2}))?$"
)
_SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
_TINT_RE = re.compile(r"^#?[0-9A-Fa-f]{6}$")
_VERSION_OS_RE = re.compile(r"^\d+(?:\.\d+)*$")
_APP_PLIST_RE = re.compile(r"^Payload/[^/]+\.app/Info\.plist$")
_APPEX_PLIST_RE = re.compile(
    r"^Payload/[^/]+\.app/PlugIns/[^/]+\.appex/Info\.plist$"
)


class InputError(Exception):
    """Clean, user-facing input problem (missing/bad IPA, bad flag value)."""


# ---------------------------------------------------------------------------
# IPA inspection
# ---------------------------------------------------------------------------

def sha256_and_size(path: Path) -> tuple[str, int]:
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
            size += len(chunk)
    return digest.hexdigest(), size


def read_plist_from_zip(zf: zipfile.ZipFile, name: str) -> dict:
    try:
        raw = zf.read(name)
    except KeyError as exc:  # pragma: no cover - guarded by caller listing
        raise InputError(f"missing entry in IPA: {name}") from exc
    try:
        plist = plistlib.loads(raw)
    except Exception as exc:
        raise InputError(f"unparsable Info.plist ({name}): {exc}") from exc
    if not isinstance(plist, dict):
        raise InputError(f"Info.plist is not a dictionary: {name}")
    return plist


def privacy_permissions(plists: list[dict]) -> dict[str, str]:
    """All ``*UsageDescription`` string pairs; later plists win on conflict.

    Callers pass extension plists first and the main app plist last, so the
    main app's wording wins if keys collide.
    """
    merged: dict[str, str] = {}
    for plist in plists:
        for key in sorted(plist):
            value = plist[key]
            if key.endswith("UsageDescription") and isinstance(value, str) and value:
                merged[key] = value
    return merged


def inspect_ipa(ipa_path: Path, bundle_id_override: str | None) -> dict:
    """Return the merged facts needed from the IPA's Info.plist files."""
    if not ipa_path.is_file():
        raise InputError(f"IPA not found: {ipa_path}")
    if not zipfile.is_zipfile(ipa_path):
        raise InputError(f"not a zip/IPA file: {ipa_path}")

    with zipfile.ZipFile(ipa_path) as zf:
        names = zf.namelist()
        app_plists = sorted(n for n in names if _APP_PLIST_RE.match(n))
        if not app_plists:
            raise InputError(
                "no Payload/<App>.app/Info.plist found in IPA; "
                "expected Payload/SmartTube.app/Info.plist"
            )

        candidates = [(name, read_plist_from_zip(zf, name)) for name in app_plists]
        if len(candidates) == 1:
            main_name, main_plist = candidates[0]
        else:
            matching = [
                (n, p)
                for n, p in candidates
                if str(p.get("CFBundleIdentifier", "")) == (bundle_id_override or "")
            ]
            if len(matching) != 1:
                found = ", ".join(
                    f"{n} ({p.get('CFBundleIdentifier', '?')})" for n, p in candidates
                )
                raise InputError(
                    "multiple .app bundles in IPA; pass --bundle-id to pick one. "
                    f"Found: {found}"
                )
            main_name, main_plist = matching[0]

        appex_plists = [
            read_plist_from_zip(zf, name)
            for name in sorted(names)
            if _APPEX_PLIST_RE.match(name)
        ]

    return {
        "main_plist_name": main_name,
        "plist": main_plist,
        # Extensions first so the main app's wording wins on key conflicts.
        "privacy": privacy_permissions([*appex_plists, main_plist]),
    }


def plist_string(plist: dict, key: str) -> str | None:
    value = plist.get(key)
    if value is None:
        return None
    text = str(value).strip()
    return text or None


def category_from_plist(plist: dict) -> str | None:
    raw = plist_string(plist, "LSApplicationCategoryType") or ""
    prefix = "public.app-category."
    if raw.startswith(prefix):
        suffix = raw[len(prefix):].lower()
        if suffix in ALLOWED_CATEGORIES:
            return suffix
    return None


# ---------------------------------------------------------------------------
# Dates
# ---------------------------------------------------------------------------

def normalize_release_date(raw: str) -> str:
    """Normalize YYYY-MM-DD or an ISO 8601 datetime to full UTC offset form."""
    text = raw.strip()
    try:
        if _DATE_ONLY_RE.match(text):
            moment = datetime.strptime(text, "%Y-%m-%d").replace(
                tzinfo=timezone.utc
            )
        else:
            candidate = text[:-1] + "+00:00" if text.endswith("Z") else text
            moment = datetime.fromisoformat(candidate)
            if moment.tzinfo is None:
                moment = moment.replace(tzinfo=timezone.utc)
            moment = moment.astimezone(timezone.utc)
    except ValueError as exc:
        raise InputError(
            f"invalid --date {raw!r}: expected YYYY-MM-DD or ISO 8601 datetime ({exc})"
        ) from exc
    return moment.strftime("%Y-%m-%dT%H:%M:%S+00:00")


# ---------------------------------------------------------------------------
# Source construction + self-check
# ---------------------------------------------------------------------------

def build_source(args: argparse.Namespace, facts: dict, sha256: str, size: int) -> dict:
    plist = facts["plist"]

    version = args.version or plist_string(plist, "CFBundleShortVersionString")
    if not version:
        raise InputError(
            "no version: pass --version or provide CFBundleShortVersionString "
            "in the IPA Info.plist"
        )
    build_version = args.build_version or plist_string(plist, "CFBundleVersion")
    bundle_id = args.bundle_id or plist_string(plist, "CFBundleIdentifier")
    if not bundle_id:
        raise InputError(
            "no bundle identifier: pass --bundle-id or provide "
            "CFBundleIdentifier in the IPA Info.plist"
        )
    app_name = (
        plist_string(plist, "CFBundleDisplayName")
        or plist_string(plist, "CFBundleName")
        or "TufeinTube"
    )
    min_os_version = (
        args.min_os_version or plist_string(plist, "MinimumOSVersion")
    )

    version_tag = version[1:] if version.startswith("v") and version[1:2].isdigit() else version
    download_url = args.download_url or (
        f"https://github.com/{REPO_OWNER_REPO}/releases/download/"
        f"v{version_tag}/TufeinTube-{version_tag}.ipa"
    )

    if args.entitlement:
        entitlements = sorted({e.strip() for e in args.entitlement if e.strip()})
    else:
        entitlements = sorted(DEFAULT_ENTITLEMENTS)

    version_entry: dict = {"version": version}
    if build_version:
        version_entry["buildVersion"] = build_version
    version_entry["date"] = normalize_release_date(args.date)
    version_entry["localizedDescription"] = (
        args.version_description or f"TufeinTube {version} via AltStore."
    )
    version_entry["downloadURL"] = download_url
    version_entry["size"] = size
    version_entry["sha256"] = sha256
    if min_os_version:
        version_entry["minOSVersion"] = min_os_version

    app_entry: dict = {
        "name": app_name,
        "bundleIdentifier": bundle_id,
        "developerName": args.developer_name,
        "subtitle": APP_SUBTITLE,
        "localizedDescription": APP_LOCALIZED_DESCRIPTION,
        "iconURL": args.icon_url,
        "tintColor": args.tint_color,
    }
    category = category_from_plist(plist)
    if category:
        app_entry["category"] = category
    app_entry["appPermissions"] = {
        "entitlements": entitlements,
        "privacy": facts["privacy"],
    }
    app_entry["versions"] = [version_entry]

    return {
        "name": SOURCE_NAME,
        "subtitle": SOURCE_SUBTITLE,
        "iconURL": args.icon_url,
        "website": DEFAULT_WEBSITE_URL,
        "tintColor": args.tint_color,
        "apps": [app_entry],
    }


def _is_http_url(value: object) -> bool:
    return isinstance(value, str) and value.startswith(("https://", "http://"))


def validate_source(source: dict) -> list[str]:
    """Schema self-check mirroring the verified Decodable contracts."""
    errors: list[str] = []

    def require_string(container: dict, key: str, where: str) -> None:
        value = container.get(key)
        if not isinstance(value, str) or not value.strip():
            errors.append(f"{where}.{key}: required non-empty string missing")

    if not isinstance(source, dict):
        return ["source: top level must be a JSON object"]

    require_string(source, "name", "source")
    apps = source.get("apps")
    if not isinstance(apps, list) or not apps:
        errors.append("source.apps: required non-empty array missing")
        return errors

    seen_bundle_ids: set[str] = set()
    for index, app in enumerate(apps):
        where = f"source.apps[{index}]"
        if not isinstance(app, dict):
            errors.append(f"{where}: must be an object")
            continue
        for key in ("name", "bundleIdentifier", "developerName",
                    "localizedDescription", "iconURL"):
            require_string(app, key, where)
        if not _is_http_url(app.get("iconURL")):
            errors.append(f"{where}.iconURL: must be an http(s) URL")
        tint = app.get("tintColor")
        if tint is not None and not (isinstance(tint, str) and _TINT_RE.match(tint)):
            errors.append(f"{where}.tintColor: must be a 6-digit hex color")
        category = app.get("category")
        if category is not None and category not in ALLOWED_CATEGORIES:
            errors.append(f"{where}.category: {category!r} not in {ALLOWED_CATEGORIES}")

        bundle_id = app.get("bundleIdentifier")
        if isinstance(bundle_id, str):
            if bundle_id in seen_bundle_ids:
                errors.append(f"{where}.bundleIdentifier: duplicate {bundle_id!r}")
            seen_bundle_ids.add(bundle_id)

        permissions = app.get("appPermissions")
        if permissions is not None:
            if not isinstance(permissions, dict):
                errors.append(f"{where}.appPermissions: must be an object")
            else:
                entitlements = permissions.get("entitlements", [])
                if not isinstance(entitlements, list) or not all(
                    isinstance(item, str) for item in entitlements
                ):
                    errors.append(f"{where}.appPermissions.entitlements: must be [String]")
                privacy = permissions.get("privacy", {})
                if not isinstance(privacy, dict) or not all(
                    isinstance(k, str) and isinstance(v, str) and v.strip()
                    for k, v in privacy.items()
                ):
                    errors.append(
                        f"{where}.appPermissions.privacy: must map "
                        "NS...UsageDescription keys to non-empty strings"
                    )

        versions = app.get("versions")
        if not isinstance(versions, list) or not versions:
            errors.append(f"{where}.versions: required non-empty array missing")
            continue
        seen_versions: set[str] = set()
        for v_index, entry in enumerate(versions):
            v_where = f"{where}.versions[{v_index}]"
            if not isinstance(entry, dict):
                errors.append(f"{v_where}: must be an object")
                continue
            require_string(entry, "version", v_where)
            date = entry.get("date")
            if not isinstance(date, str) or not _ISO8601_RE.match(date):
                errors.append(
                    f"{v_where}.date: must be ISO 8601 "
                    "(YYYY-MM-DD or YYYY-MM-DDTHH:MM:SS with time zone)"
                )
            if not _is_http_url(entry.get("downloadURL")):
                errors.append(f"{v_where}.downloadURL: must be an http(s) URL")
            size = entry.get("size")
            if not isinstance(size, int) or isinstance(size, bool) or size <= 0:
                errors.append(f"{v_where}.size: must be a positive integer (bytes)")
            sha256 = entry.get("sha256")
            if sha256 is not None and not (
                isinstance(sha256, str) and _SHA256_RE.match(sha256)
            ):
                errors.append(f"{v_where}.sha256: must be 64 lowercase hex characters")
            min_os = entry.get("minOSVersion")
            if min_os is not None and not (
                isinstance(min_os, str) and _VERSION_OS_RE.match(min_os)
            ):
                errors.append(f"{v_where}.minOSVersion: must look like '17.0'")
            version_key = f"{entry.get('version')}|{entry.get('buildVersion') or 'nil'}"
            if version_key in seen_versions:
                errors.append(f"{v_where}: duplicate version {version_key!r}")
            seen_versions.add(version_key)

    return errors


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def env_default(name: str) -> str | None:
    value = os.environ.get(name, "").strip()
    return value or None


def default_output_path() -> Path:
    # scripts/<this file> -> repo root is the parent of scripts/, so the
    # default works from any cwd as long as the script stays in scripts/.
    repo_root = Path(__file__).resolve().parent.parent
    return repo_root / "altstore" / "source.json"


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Generate altstore/source.json (an AltStore Source) from a built "
            "TufeinTube IPA. Computes the IPA size and SHA-256, reads version, "
            "build number, bundle identifier, minimum iOS version and privacy "
            "usage descriptions from the IPA's Info.plist files. "
            "Schema sources are cited in this script's header docstring."
        ),
        epilog=(
            "example: python3 scripts/generate_altstore_source.py "
            "--ipa TufeinTube-4.0.0.ipa --version 4.0.0 --build-version 36 "
            "--date 2026-12-20\n"
            "environment overrides: ALTSTORE_IPA, ALTSTORE_VERSION, "
            "ALTSTORE_BUILD_VERSION, ALTSTORE_BUNDLE_ID, ALTSTORE_DOWNLOAD_URL, "
            "ALTSTORE_ICON_URL, ALTSTORE_DATE, ALTSTORE_OUTPUT"
        ),
    )
    env_ipa = env_default("ALTSTORE_IPA")
    parser.add_argument(
        "--ipa",
        required=env_ipa is None,
        default=env_ipa,
        help="path to the .ipa to describe (env: ALTSTORE_IPA)",
    )
    parser.add_argument(
        "--version",
        default=env_default("ALTSTORE_VERSION"),
        help="marketing version; default: CFBundleShortVersionString from the "
        "IPA Info.plist (env: ALTSTORE_VERSION)",
    )
    parser.add_argument(
        "--build-version",
        default=env_default("ALTSTORE_BUILD_VERSION"),
        help="build number; default: CFBundleVersion from the IPA Info.plist "
        "(env: ALTSTORE_BUILD_VERSION)",
    )
    parser.add_argument(
        "--bundle-id",
        default=env_default("ALTSTORE_BUNDLE_ID"),
        help="bundle identifier; default: CFBundleIdentifier from the IPA "
        "Info.plist (env: ALTSTORE_BUNDLE_ID)",
    )
    parser.add_argument(
        "--download-url",
        default=env_default("ALTSTORE_DOWNLOAD_URL"),
        help="IPA download URL; default: https://github.com/Tufein/TufeinTube/"
        "releases/download/v<version>/TufeinTube-<version>.ipa "
        "(env: ALTSTORE_DOWNLOAD_URL)",
    )
    parser.add_argument(
        "--icon-url",
        default=env_default("ALTSTORE_ICON_URL") or DEFAULT_ICON_URL,
        help="1024px icon URL for source and app (env: ALTSTORE_ICON_URL)",
    )
    parser.add_argument(
        "--date",
        default=env_default("ALTSTORE_DATE")
        or datetime.now(timezone.utc).strftime("%Y-%m-%d"),
        help="release date, YYYY-MM-DD or ISO 8601 datetime; default: today UTC "
        "(env: ALTSTORE_DATE)",
    )
    parser.add_argument(
        "--output",
        default=env_default("ALTSTORE_OUTPUT"),
        help="output JSON path; default: altstore/source.json next to this "
        "script's repo root (env: ALTSTORE_OUTPUT)",
    )
    parser.add_argument(
        "--min-os-version",
        default=None,
        help="override minimum iOS version; default: MinimumOSVersion from the "
        "IPA Info.plist, omitted if absent",
    )
    parser.add_argument(
        "--entitlement",
        action="append",
        default=None,
        metavar="KEY",
        help="repeatable; replaces the default entitlement list "
        f"(default: {', '.join(DEFAULT_ENTITLEMENTS)})",
    )
    parser.add_argument(
        "--tint-color",
        default=DEFAULT_TINT_COLOR,
        help=f"hex tint for source and app (default: {DEFAULT_TINT_COLOR})",
    )
    parser.add_argument(
        "--developer-name",
        default=DEFAULT_DEVELOPER_NAME,
        help=f"developerName shown in AltStore (default: {DEFAULT_DEVELOPER_NAME})",
    )
    parser.add_argument(
        "--version-description",
        default=None,
        help="what's-new text for this version; default: 'TufeinTube "
        "<version> via AltStore.'",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)

    try:
        if not _TINT_RE.match(args.tint_color):
            raise InputError(f"invalid --tint-color {args.tint_color!r}: expected #RRGGBB")
        if args.min_os_version and not _VERSION_OS_RE.match(args.min_os_version):
            raise InputError(f"invalid --min-os-version {args.min_os_version!r}")

        ipa_path = Path(args.ipa).expanduser()
        facts = inspect_ipa(ipa_path, args.bundle_id)
        sha256, size = sha256_and_size(ipa_path)
        source = build_source(args, facts, sha256, size)
    except InputError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    errors = validate_source(source)
    if errors:
        for error in errors:
            print(f"error: invalid AltStore source: {error}", file=sys.stderr)
        return 1

    output_path = (
        Path(args.output).expanduser()
        if args.output
        else default_output_path()
    )
    output_path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(source, indent=2, ensure_ascii=False) + "\n"
    output_path.write_text(text, encoding="utf-8")

    entry_version = source["apps"][0]["versions"][0]
    print(f"wrote {output_path}")
    print(f"  {source['apps'][0]['bundleIdentifier']} {entry_version['version']}"
          + (f" ({entry_version['buildVersion']})" if entry_version.get("buildVersion") else "")
          + f"  size={size}  sha256={sha256}")
    print(f"  downloadURL: {entry_version['downloadURL']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
