#!/usr/bin/env bash
# Packs build/Kynora.app into a disk image to hand to other people, together
# with the install guide. Run Scripts/package.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Kynora.app"
[[ -d "${APP}" ]] || { echo "No ${APP}: run ./Scripts/package.sh first." >&2; exit 1; }
codesign --verify --deep --strict "${APP}"
SIGNATURE="$(codesign -dvv "${APP}" 2>&1)"
if [[ "${SIGNATURE}" != *"Authority="* ]]; then
    echo "${APP} is signed ad-hoc: people would lose their permissions with every update." >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${APP}/Contents/Info.plist")"
DMG="build/Kynora-${VERSION}.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT

ditto "${APP}" "${STAGE}/Kynora.app"
ln -s /Applications "${STAGE}/Applications"
cp "Resources/Panduan Pasang.txt" "${STAGE}/"

hdiutil create -quiet -ov -volname "Kynora ${VERSION}" -srcfolder "${STAGE}" -fs HFS+ -format UDZO "${DMG}"
hdiutil verify -quiet "${DMG}"

echo "▸ Done: ${DMG}"
du -h "${DMG}"
shasum -a 256 "${DMG}"
