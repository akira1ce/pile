#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)"
DMG_PATH="$PROJECT_ROOT/build/pile-$VERSION.dmg"
NOTES_PATH="$PROJECT_ROOT/docs/releases/$VERSION.md"

if ! command -v gh >/dev/null 2>&1; then
    echo "gh CLI is required. Install it with: brew install gh" >&2
    exit 1
fi
if ! gh auth status >/dev/null 2>&1; then
    echo "Not signed in to GitHub. Run: gh auth login" >&2
    exit 1
fi
if [[ ! -f "$DMG_PATH" ]]; then
    echo "Missing $DMG_PATH. Run ./Scripts/build-dmg.sh release first." >&2
    exit 1
fi
if [[ ! -f "$NOTES_PATH" ]]; then
    echo "Missing release notes: $NOTES_PATH" >&2
    exit 1
fi
if gh release view "$VERSION" >/dev/null 2>&1; then
    echo "Release $VERSION already exists." >&2
    exit 1
fi

gh release create "$VERSION" "$DMG_PATH" \
    --title "pile v$VERSION" \
    --notes-file "$NOTES_PATH" \
    --latest

DOWNLOAD_URL="https://github.com/akira1ce/pile/releases/download/$VERSION/pile-$VERSION.dmg"
for _ in $(seq 1 20); do
    if curl --fail --location --silent --head "$DOWNLOAD_URL" >/dev/null 2>&1; then
        break
    fi
    sleep 3
done

"$SCRIPT_DIR/publish-updates.sh"

if ! git diff --quiet -- site/appcast.xml; then
    git add site/appcast.xml
    git commit -m "feat(appcast): publish signed $VERSION release feed"
    git push origin main
    echo "Released pile $VERSION and pushed the update feed."
else
    echo "Update feed already up to date for pile $VERSION."
fi
