#!/usr/bin/env bash
# Packages FrontierAgent.app into a distributable .dmg.
#
# Uses only hdiutil, which ships with macOS — `create-dmg` and similar helpers
# are not required and are not installed here.
#
# The disk image contains the app plus an Applications symlink, which is the
# convention users expect: open the image, drag the app across.
#
# Usage: Scripts/dmg.sh [debug|release]

set -euo pipefail

CONFIGURATION="${1:-release}"
case "${CONFIGURATION}" in debug|release) ;; *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;; esac
PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="FrontierAgent"
APP_BUNDLE="${PACKAGE_DIR}/${APP_NAME}.app"
STAGING="${PACKAGE_DIR}/.build/dmg-staging"
MOUNT_POINT=""
cleanup() {
  if [[ -n "${MOUNT_POINT}" ]]; then
    hdiutil detach "${MOUNT_POINT}" -quiet || true
    rmdir "${MOUNT_POINT}" 2>/dev/null || true
  fi
  rm -rf "${STAGING}"
}
trap cleanup EXIT

cd "${PACKAGE_DIR}"

# Build first so the image can never contain a stale binary — the most annoying
# possible packaging bug, because the artefact looks fine.
echo "==> Building the app"
./Scripts/bundle.sh "${CONFIGURATION}"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "${APP_BUNDLE}/Contents/Info.plist")"
VOLUME_NAME="${APP_NAME} ${VERSION}"
SUFFIX=""
if [[ "${CONFIGURATION}" == "debug" ]]; then SUFFIX="-debug"; fi
DMG_PATH="${PACKAGE_DIR}/dist/${APP_NAME}-macos-${VERSION}-arm64${SUFFIX}.dmg"

echo "==> Staging"
rm -rf "${STAGING}" "${DMG_PATH}"
mkdir -p "${STAGING}" "${PACKAGE_DIR}/dist"
# -R preserves the bundle's symlinks and, importantly, its code signature.
cp -R "${APP_BUNDLE}" "${STAGING}/"
ln -s /Applications "${STAGING}/Applications"

cp "${PACKAGE_DIR}/Resources/INSTALL.txt" "${STAGING}/READ ME FIRST.txt"
cp "${APP_BUNDLE}/Contents/Resources/"{LICENSE,NOTICE,SOURCE.txt} "${STAGING}/"

echo "==> Creating the disk image"
# UDZO is the compressed read-only format expected for distribution.
hdiutil create \
  -volname "${VOLUME_NAME}" \
  -srcfolder "${STAGING}" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "${DMG_PATH}" >/dev/null

echo "==> Signing the image"
codesign --force --sign - "${DMG_PATH}"

echo "==> Verifying"
hdiutil verify "${DMG_PATH}" >/dev/null && echo "    image verifies"

# Mount it and confirm the app inside is intact. A signature broken by copying is
# invisible until a user tries to launch it, so it is checked here instead.
MOUNT_POINT="$(mktemp -d)"
hdiutil attach "${DMG_PATH}" -mountpoint "${MOUNT_POINT}" -nobrowse -quiet
if codesign --verify --deep --strict "${MOUNT_POINT}/${APP_NAME}.app" 2>/dev/null; then
  echo "    app signature intact inside the image"
else
  echo "    ERROR: the app's signature is broken inside the image" >&2
  exit 1
fi
ARCHITECTURES="$(lipo -archs "${MOUNT_POINT}/${APP_NAME}.app/Contents/MacOS/FrontierAgentApp")"
echo "    architectures: ${ARCHITECTURES}"
[[ "${ARCHITECTURES}" == "arm64" ]]
[[ "$(readlink "${MOUNT_POINT}/Applications")" == "/Applications" ]]
cmp "${MOUNT_POINT}/READ ME FIRST.txt" "${PACKAGE_DIR}/Resources/INSTALL.txt"
hdiutil detach "${MOUNT_POINT}" -quiet
rmdir "${MOUNT_POINT}"
MOUNT_POINT=""

rm -rf "${STAGING}"

SIZE="$(du -h "${DMG_PATH}" | awk '{print $1}')"
echo ""
echo "Built ${DMG_PATH} (${SIZE})"
echo "Volume name: ${VOLUME_NAME}"
