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
PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="FrontierAgent"
APP_BUNDLE="${PACKAGE_DIR}/${APP_NAME}.app"
STAGING="${PACKAGE_DIR}/.build/dmg-staging"
DMG_PATH="${PACKAGE_DIR}/${APP_NAME}.dmg"

cd "${PACKAGE_DIR}"

# Build first so the image can never contain a stale binary — the most annoying
# possible packaging bug, because the artefact looks fine.
echo "==> Building the app"
./Scripts/bundle.sh "${CONFIGURATION}"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "${APP_BUNDLE}/Contents/Info.plist")"
VOLUME_NAME="${APP_NAME} ${VERSION}"

echo "==> Staging"
rm -rf "${STAGING}" "${DMG_PATH}"
mkdir -p "${STAGING}"
# -R preserves the bundle's symlinks and, importantly, its code signature.
cp -R "${APP_BUNDLE}" "${STAGING}/"
ln -s /Applications "${STAGING}/Applications"

# A short README in the image, because the app needs a FrontierAgent checkout to
# do anything and discovering that after install is a bad first experience.
cat > "${STAGING}/READ ME FIRST.txt" <<'EOF'
FrontierAgent for macOS
=======================

This app is a native front end. It does NOT bundle Python — it drives the
`frontier-agent` runtime from a FrontierAgent repository checkout.

Before first launch you need:

  1. A FrontierAgent checkout with its virtual environment created:
         git clone <repo> && cd FrontierAgent
         uv sync --extra dev

  2. An API key in that checkout's .env file:
         OPENAI_API_KEY=...
         OPENAI_BASE_URL=...
         OPENAI_MODEL=...

On first launch the app asks for two folders:

  • the checkout above
  • a project folder for the agent to work in
    (this must NOT be the checkout — the agent writes its runs there)

Because the app is signed ad-hoc rather than notarised, macOS will refuse to
open it on the first try. Right-click the app and choose Open, then confirm.

A note on the sandbox: on macOS this runs the agent in `--native` mode, which is
not an OS-level sandbox. Approved shell commands run with your user's full
permissions. The approval prompt is the actual boundary — read what it asks for.
EOF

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
  hdiutil detach "${MOUNT_POINT}" -quiet
  rmdir "${MOUNT_POINT}"
  exit 1
fi
ARCHITECTURES="$(lipo -archs "${MOUNT_POINT}/${APP_NAME}.app/Contents/MacOS/FrontierAgentApp")"
echo "    architectures: ${ARCHITECTURES}"
hdiutil detach "${MOUNT_POINT}" -quiet
rmdir "${MOUNT_POINT}"

rm -rf "${STAGING}"

SIZE="$(du -h "${DMG_PATH}" | awk '{print $1}')"
echo ""
echo "Built ${DMG_PATH} (${SIZE})"
echo "Volume name: ${VOLUME_NAME}"
