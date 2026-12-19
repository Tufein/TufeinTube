> status: current (2026-12-19)

# How to cut a release

**When to use:** bumping the version, preparing a changelog entry, and producing the
reproducible source zip before tagging a TufeinTube release.

TufeinTube is distributed as source plus a personal Xcode build (Personal Team). There is
no App Store/TestFlight release flow in the personal roadmap; `scripts/testflight_upload.sh`
is an upstream helper and not part of this checklist.

## 1. Bump the version (maintainer, in Xcode UI)

The Xcode project currently has the TufeinTube values in
`SmartTubeApp/SmartTubeApp.xcodeproj/project.pbxproj` (project-level Debug and
Release configurations; the **SmartTube** app target adds its own
`CURRENT_PROJECT_VERSION`):

- `MARKETING_VERSION = 1.2.2`
- `CURRENT_PROJECT_VERSION = 25`

That bump (upstream `5.6`/`24` → `1.2.2`/`25`) is done. For the next release, bump
from there — next version above `1.2.2`, build above `25`, monotonically. **Agents
cannot edit `project.pbxproj`** (the repository hook blocks it, and hand-editing it
is against the project rules), so the maintainer must change these in Xcode's
target editor:

1. Open `SmartTube.xcworkspace`, select the **SmartTube** target → **General** (or
   Identity and Type in the File Inspector), set **Version** to the next version
   (above `1.2.2`) and increment **Build** above `25`.
2. Check the other shipped targets (`Smart Tube`, extensions/widget if you ship them)
   and align their version/build if needed. (They normally have no
   `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` of their own and inherit the
   project-level values; the embedded extensions show the same version/build as the
   app.)
3. `SmartTubeApp/Config/Base.xcconfig` is **not wired into the project** — the project
   has no `.xcconfig` file reference and no target has a base configuration, so
   editing `Base.xcconfig` (currently aligned to `1.2.2`/`25`) has no effect. Do not
   rely on it as a version source until the maintainer wires it in Xcode and removes
   the hardcoded pbxproj values.
4. The About screen reads `CFBundleShortVersionString` from the built app's Info.plist
   (`MARKETING_VERSION`), so verify the built app shows the new version (e.g. after
   `just build`, check `CFBundleShortVersionString`/`CFBundleVersion` in the built
   `SmartTube.app/Info.plist` with `plutil -p`). Update `TUFEIN-RELEASE-NOTES.md` and
   any README/roadmap version references to match.

## 2. Changelog

`just changelog` regenerates the `Unreleased` section of `CHANGELOG.md` from Conventional
Commits since the last tag (`cliff.toml`). Review and edit before committing — it is a
draft, not a final copy-paste.

## 3. Quality gates and builds

```bash
just ci           # secrets-check + doc-links + format-check + lint + unit tests
just build        # iOS simulator compile check (no signing)
just build-tvos   # tvOS simulator compile check (no signing)
just build-macos  # native macOS compile check (no signing; not Catalyst)
```

All four must pass on a clean checkout (with placeholder `Secrets.xcconfig` /
`GoogleService-Info.plist` copied from the `.example` files). Do not tag if `just ci`
fails. `just format-check` lints Swift files changed in the branch/PR plus working-tree
changes (so legacy unformatted files outside the change set do not block, but new edits
must be formatted). `just lint` uses the committed `.swiftlint.baseline`; refresh it
deliberately with `just lint-baseline` only when accepting existing violations.

## 4. Reproducible source zip

```bash
scripts/release_zip.sh <version>   # e.g. 1.2.2 for the current version; use the version being cut
```

- Requires the release changes to be **committed** — the script runs `git archive HEAD`
  (it warns if tracked files have uncommitted changes, and untracked files are never
  included).
- Output defaults to `releases/TufeinTube-<version>.zip` (the `releases/` directory is
  gitignored); override with `ZIP_OUT=/path/file.zip` or `VERSION=...`.
- `git archive` makes the archive deterministic for a given commit (fixed entry order,
  timestamps, and permissions). It automatically excludes `.git`, ignored files such as
  `Secrets.xcconfig` and `GoogleService-Info.plist`, and local build directories
  (`SmartTubeIOS/.build`, `DerivedData`).
- The script then lists the archive and fails if it contains any `.git/`, `.build/`,
  `DerivedData/`, `Secrets.xcconfig`, or `GoogleService-Info.plist` path, and runs
  `unzip -tq` (testzip) before printing success.
- Keep the `.example` files in the zip; they contain placeholder values only. Verify
  `scripts/check-no-secrets.sh` is clean before tagging.

## 5. Tag and publish

```bash
git tag -a v<version> -m "TufeinTube <version>"
git push origin main --tags
```

Attach `releases/TufeinTube-<version>.zip` (and/or the source tag) to the GitHub release.
Because TufeinTube is GPL-3.0, the corresponding source (this repository at the tag,
plus upstream SmartTubeIOS attribution and `THIRD_PARTY_NOTICES.md` / `LICENSE`) must
remain publicly available with any distributed build. If you publish a compiled app
build, include or link the source tag and the notices/privacy documents.

## Manual signing / device build (not automated)

Signing and installing on a personal device are still manual Xcode steps:

1. Choose your Personal Team for the **SmartTube** target in Xcode (extensions/widgets
   need their own team + unique bundle IDs, or remove them from Embed phases — see
   `TUFEIN-README.md`).
2. Make sure `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist` exists (copy the
   `.example` file if needed). With analytics disabled by default Firebase is not
   configured; only replace it with a real Firebase plist if you opt in.
3. Select your iPhone and Run (⌘R). Trust the developer profile on device on first run.

App Store Connect / TestFlight upload steps are not maintained for TufeinTube personal
builds; whoever adopts that flow should document the exact steps here.
