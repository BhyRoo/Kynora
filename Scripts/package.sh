#!/usr/bin/env bash
# Builds Kynora and assembles a runnable macOS application bundle.
#
# There is no Xcode on this machine, so the bundle is assembled by hand from
# the SwiftPM product: binary, Info.plist, icon, and a signature (which
# UserNotifications requires in order to deliver anything).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP_NAME="Kynora"
BUNDLE_ID="com.kynora.app"
# The only place the version is written down: version, then build number.
{ read -r VERSION; read -r BUILD; } < VERSION
DEST="build/${APP_NAME}.app"

echo "▸ Building (${CONFIG})…"
swift build -c "${CONFIG}" --product "${APP_NAME}"
BINARY="$(swift build -c "${CONFIG}" --show-bin-path)/${APP_NAME}"

echo "▸ Assembling ${DEST}…"
rm -rf "${DEST}"
mkdir -p "${DEST}/Contents/MacOS" "${DEST}/Contents/Resources"
cp "${BINARY}" "${DEST}/Contents/MacOS/${APP_NAME}"
cp Resources/Kynora.icns CHANGELOG.md "${DEST}/Contents/Resources/"

cat > "${DEST}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>Kynora</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSHumanReadableCopyright</key><string>Kynora — Track Your Day. Grow Every Day.</string>
    <key>NSUserNotificationAlertStyle</key><string>alert</string>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Kynora shows your meetings and invitations next to your tasks, so you can spot clashes and add events to your plan. It only reads your calendars.</string>
    <key>NSCalendarsUsageDescription</key><string>Kynora shows your meetings and invitations next to your tasks, so you can spot clashes and add events to your plan. It only reads your calendars.</string>
    <key>NSScreenCaptureUsageDescription</key><string>Kynora takes a screenshot every few minutes while a task is running, only if you turn that on.</string>
    <key>NSAppleEventsUsageDescription</key><string>Kynora hands your progress summary to Mail, only if you turn that on.</string>
    <key>NSFileProviderDomainUsageDescription</key><string>Kynora puts a copy of your backup in the cloud folder you choose.</string>
    <key>LSUIElement</key><false/>
</dict>
</plist>
PLIST

printf 'APPL????' > "${DEST}/Contents/PkgInfo"

# A fixed certificate keeps the app's identity the same across builds. With an
# ad-hoc signature every build is a new app to macOS, which then forgets the
# calendar, screen recording and Mail permissions.
IDENTITY="Kynora Signing"
IDENTITIES="$(security find-identity -p codesigning)"
if [[ "${IDENTITIES}" == *"\"${IDENTITY}\""* ]]; then
    echo "▸ Signing (${IDENTITY})…"
    codesign --force --deep --sign "${IDENTITY}" "${DEST}"
else
    echo "▸ Signing (ad-hoc): no “${IDENTITY}” certificate, macOS will ask for permissions again after every install." >&2
    codesign --force --deep --sign - "${DEST}"
fi

echo "▸ Done: ${DEST}"
du -sh "${DEST}"
