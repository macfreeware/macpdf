#!/bin/bash
# Builds MacPdf.app into ./build.
#   (no option)  release build for this Mac only, quick
#   --universal  Apple Silicon + Intel
#   --zip        universal build, plus build/release/MacPdf.zip and MacPdf.zip.sha256;
#                the in-app updater looks for these two names, so they carry no version number
#   --install    copy the app to /Applications
#   --debug      debug build (enables the MACPDF_* test hooks)
# The version is CFBundleShortVersionString in Resources/Info.plist.
# Signing: SIGN_IDENTITY="Developer ID Application: …" signs with that identity; otherwise ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-}"
CONFIG=release
ARCHS=()
case "$MODE" in
    --zip|--universal) ARCHS=(--arch arm64 --arch x86_64) ;;
    --debug) CONFIG=debug ;;
esac

swift build -c "$CONFIG" --product MacPdf ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"
APP="build/MacPdf.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/MacPdf" "$APP/Contents/MacOS/MacPdf"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/AppIcon.png "$APP/Contents/Resources/"
cp LICENSE "$APP/Contents/Resources/LICENSE"
# Translations: Turkish is the source language, English is translated.
cp -R Resources/*.lproj "$APP/Contents/Resources/"

# Build number and commit from git, when available.
PB=/usr/libexec/PlistBuddy
if git rev-parse HEAD >/dev/null 2>&1; then
    "$PB" -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$APP/Contents/Info.plist"
    "$PB" -c "Add :MacPdfCommit string $(git rev-parse --short HEAD)" "$APP/Contents/Info.plist"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP" >/dev/null
fi

VERSION="$("$PB" -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
case "$MODE" in
--zip)
    mkdir -p build/release
    ZIP="build/release/MacPdf.zip"
    rm -f "$ZIP" "$ZIP.sha256"
    # The zip holds a MacPdf folder with the app and the GPL license text.
    STAGE="build/release/MacPdf"
    rm -rf "$STAGE"; mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    cp LICENSE "$STAGE/LICENSE.txt"
    # --noextattr: macOS attributes (com.apple.provenance) must not end up in the zip as "._" files.
    ditto -c -k --norsrc --noextattr --keepParent "$STAGE" "$ZIP"
    rm -rf "$STAGE"
    (cd build/release && shasum -a 256 MacPdf.zip > MacPdf.zip.sha256)
    # What the updater will check: an intact app of this version, in this place.
    CHECK="$(mktemp -d)"
    ditto -x -k "$ZIP" "$CHECK"
    codesign --verify --deep --strict "$CHECK/MacPdf/MacPdf.app"
    [[ "$("$PB" -c "Print :CFBundleShortVersionString" "$CHECK/MacPdf/MacPdf.app/Contents/Info.plist")" == "$VERSION" ]]
    lipo -archs "$CHECK/MacPdf/MacPdf.app/Contents/MacOS/MacPdf"
    rm -rf "$CHECK"
    echo "Paket: $ZIP ($VERSION)"
    ;;
--install)
    rm -rf /Applications/MacPdf.app
    cp -R "$APP" /Applications/
    echo "Kuruldu: /Applications/MacPdf.app ($VERSION)"
    ;;
*)
    echo "Hazır: $APP ($VERSION)"
    ;;
esac
