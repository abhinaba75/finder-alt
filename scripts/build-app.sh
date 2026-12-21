#!/bin/bash
# Builds dist/Aster.app from the Swift package.
# Run on macOS 15 or later with Xcode 16 (or a Swift 6 toolchain) installed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: Aster.app must be built on macOS. This machine is $(uname -s)." >&2
    exit 1
fi

CONFIGURATION="${CONFIGURATION:-release}"
PRODUCT="Aster"
DIST_DIR="$ROOT/dist"
APP_BUNDLE="$DIST_DIR/$PRODUCT.app"
CONTENTS="$APP_BUNDLE/Contents"

HELPER_PRODUCT="AsterConvert"
echo "Building $PRODUCT ($CONFIGURATION)..."
# Use separate scratch paths for the app and the CLI: on a case-insensitive
# volume the "aster" product would otherwise share the output path of the
# "Aster" app, and test builds would share its build folder.
APP_SCRATCH="$ROOT/.build/app"
swift build -c "$CONFIGURATION" --scratch-path "$APP_SCRATCH" --product "$PRODUCT"
swift build -c "$CONFIGURATION" --scratch-path "$APP_SCRATCH" --product "$HELPER_PRODUCT"
CLI_PRODUCT="aster"
CLI_BUILD_PRODUCT="AsterCLI"
CLI_SCRATCH="$ROOT/.build/cli"
swift build -c "$CONFIGURATION" --product "$CLI_BUILD_PRODUCT" --scratch-path "$CLI_SCRATCH"
BIN_DIR="$(swift build -c "$CONFIGURATION" --scratch-path "$APP_SCRATCH" --show-bin-path)"
CLI_BIN_DIR="$(swift build -c "$CONFIGURATION" --scratch-path "$CLI_SCRATCH" --show-bin-path)"
BIN="$BIN_DIR/$PRODUCT"
if [[ ! -x "$BIN" ]]; then
    echo "error: built executable not found at $BIN" >&2
    exit 1
fi
HELPER_BIN="$BIN_DIR/$HELPER_PRODUCT"
if [[ ! -x "$HELPER_BIN" ]]; then
    echo "error: built helper not found at $HELPER_BIN" >&2
    exit 1
fi
CLI_BIN="$CLI_BIN_DIR/$CLI_BUILD_PRODUCT"
if [[ ! -x "$CLI_BIN" ]]; then
    echo "error: built CLI not found at $CLI_BIN" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Helpers" "$CONTENTS/Resources"
cp "$BIN" "$CONTENTS/MacOS/$PRODUCT"
cp "$HELPER_BIN" "$CONTENTS/Helpers/$HELPER_PRODUCT"
cp "$CLI_BIN" "$CONTENTS/Helpers/$CLI_PRODUCT"
cp "$ROOT/Packaging/Info.plist" "$CONTENTS/Info.plist"
printf 'APPL????' > "$CONTENTS/PkgInfo"

if [[ -f "$ROOT/Packaging/AppIcon.icns" ]]; then
    cp "$ROOT/Packaging/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi

# String Catalog for the donut and Conversions windows.
if [[ -f "$ROOT/Sources/AsterCore/Resources/Localizable.xcstrings" ]]; then
    cp "$ROOT/Sources/AsterCore/Resources/Localizable.xcstrings" "$CONTENTS/Resources/Localizable.xcstrings"
fi
for bundle in "$BIN_DIR"/*.bundle; do
    if [[ -d "$bundle" ]]; then
        cp -R "$bundle" "$CONTENTS/Resources/"
    fi
done

# Ad-hoc signing lets the app run on the Mac that built it. For distribution,
# set CODE_SIGN_IDENTITY to a Developer ID Application identity.
# scripts/build-dmg.sh packages the app as a DMG and adds optional notarization.
IDENTITY="${CODE_SIGN_IDENTITY:--}"
HELPER_PATH="$CONTENTS/Helpers/$HELPER_PRODUCT"
CLI_PATH="$CONTENTS/Helpers/$CLI_PRODUCT"
if [[ "$IDENTITY" == "-" ]]; then
    echo "Signing ad-hoc..."
    codesign --force --sign - "$HELPER_PATH"
    codesign --force --sign - "$CLI_PATH"
    codesign --force --sign - "$APP_BUNDLE"
else
    echo "Signing with $IDENTITY..."
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$HELPER_PATH"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$CLI_PATH"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP_BUNDLE"
fi

codesign --verify --strict "$APP_BUNDLE"
echo "Built $APP_BUNDLE"
