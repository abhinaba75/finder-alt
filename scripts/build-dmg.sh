#!/bin/bash
# Builds a release arm64 Aster.app and packages it as a compressed DMG.
# Run on an Apple Silicon Mac with macOS 15 or later and Xcode 16 or later.
# Optional environment variables:
#   CODE_SIGN_IDENTITY  "Developer ID Application: ..." for distribution signing
#   NOTARY_APPLE_ID, NOTARY_PASSWORD, NOTARY_TEAM_ID  to notarize and staple
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: the DMG must be built on macOS. This machine is $(uname -s)." >&2
    exit 1
fi

if [[ "$(uname -m)" != "arm64" ]]; then
    echo "error: build the arm64 DMG on an Apple Silicon Mac (found $(uname -m))." >&2
    exit 1
fi

PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Packaging/Info.plist")"

if [[ -n "${NOTARY_APPLE_ID:-}${NOTARY_PASSWORD:-}${NOTARY_TEAM_ID:-}" ]]; then
    if [[ -z "${NOTARY_APPLE_ID:-}" || -z "${NOTARY_PASSWORD:-}" || -z "${NOTARY_TEAM_ID:-}" ]]; then
        echo "error: set all of NOTARY_APPLE_ID, NOTARY_PASSWORD and NOTARY_TEAM_ID, or none of them." >&2
        exit 1
    fi
    if [[ "${CODE_SIGN_IDENTITY:--}" == "-" ]]; then
        echo "error: notarization needs CODE_SIGN_IDENTITY set to a Developer ID Application identity." >&2
        exit 1
    fi
fi

# A published tag must match the app version and use Developer ID signing and
# notarization. Branch and local builds can still be ad-hoc signed.
if [[ "${GITHUB_REF_TYPE:-}" == "tag" ]]; then
    if [[ "${GITHUB_REF_NAME:-}" != "v${PLIST_VERSION}" ]]; then
        echo "error: tag ${GITHUB_REF_NAME:-} does not match v${PLIST_VERSION} from Packaging/Info.plist." >&2
        exit 1
    fi
    if [[ "${CODE_SIGN_IDENTITY:--}" == "-" ]]; then
        echo "error: tagged releases need CODE_SIGN_IDENTITY set to a Developer ID Application identity." >&2
        exit 1
    fi
    if [[ -z "${NOTARY_APPLE_ID:-}" || -z "${NOTARY_PASSWORD:-}" || -z "${NOTARY_TEAM_ID:-}" ]]; then
        echo "error: tagged releases need NOTARY_APPLE_ID, NOTARY_PASSWORD and NOTARY_TEAM_ID." >&2
        exit 1
    fi
fi

CONFIGURATION=release "$ROOT/scripts/build-app.sh"

APP="$ROOT/dist/Aster.app"
PLIST="$APP/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/Aster")"
if [[ "$ARCHS" != "arm64" ]]; then
    echo "error: expected an arm64-only executable, got: $ARCHS" >&2
    exit 1
fi

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/aster-dmg.XXXXXX")"
cleanup() {
    rm -rf "$STAGING"
}
trap cleanup EXIT

cp -R "$APP" "$STAGING/Aster.app"
ln -s /Applications "$STAGING/Applications"

DMG="$ROOT/dist/Aster-${VERSION}-arm64.dmg"
DMG_NAME="$(basename "$DMG")"
rm -f "$DMG" "$DMG.sha256"
echo "Creating $DMG..."
hdiutil create \
    -volname "Aster $VERSION" \
    -srcfolder "$STAGING" \
    -format UDZO \
    -ov \
    "$DMG"
hdiutil verify "$DMG"

if [[ -n "${NOTARY_APPLE_ID:-}" ]]; then
    echo "Submitting DMG for notarization..."
    xcrun notarytool submit "$DMG" \
        --apple-id "$NOTARY_APPLE_ID" \
        --password "$NOTARY_PASSWORD" \
        --team-id "$NOTARY_TEAM_ID" \
        --wait
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
fi

( cd "$ROOT/dist" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256" )
echo "Built $DMG"
cat "$DMG.sha256"
