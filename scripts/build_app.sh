#!/bin/bash
# Builds MacPdf.app into ./build. Options can be combined, e.g. --zip --install.
#   (no option)  release build for this Mac only, quick
#   --universal  Apple Silicon + Intel
#   --zip        universal build, plus build/release/MacPdf.zip and MacPdf.zip.sha256;
#                the in-app updater looks for these two names, so they carry no version number
#   --install    copy the app to /Applications
#   --debug      debug build (enables the MACPDF_* test hooks); not with --zip
#   --help       this text
# The version is CFBundleShortVersionString in Resources/Info.plist.
# Signing: SIGN_IDENTITY="Developer ID Application: …" signs with that identity; otherwise ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=0 MAKE_ZIP=0 INSTALL=0 DEBUG=0
for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
        --zip) MAKE_ZIP=1; UNIVERSAL=1 ;;
        --install) INSTALL=1 ;;
        --debug) DEBUG=1 ;;
        -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Bilinmeyen seçenek: $arg (seçenekler: --universal --zip --install --debug)" >&2; exit 2 ;;
    esac
done
if (( MAKE_ZIP && DEBUG )); then
    echo "--zip ile --debug birlikte olmaz: dağıtılan paket test kancalarını içermemeli." >&2
    exit 2
fi
CONFIG=release
ARCHS=()
if (( DEBUG )); then CONFIG=debug; fi
if (( UNIVERSAL )); then ARCHS=(--arch arm64 --arch x86_64); fi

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
if (( MAKE_ZIP )); then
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
fi
if (( INSTALL )); then
    rm -rf /Applications/MacPdf.app
    cp -R "$APP" /Applications/
    echo "Kuruldu: /Applications/MacPdf.app ($VERSION)"
fi
if (( ! MAKE_ZIP && ! INSTALL )); then
    echo "Hazır: $APP ($VERSION)"
fi
