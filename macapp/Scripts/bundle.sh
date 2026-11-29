#!/usr/bin/env bash
# Builds FrontierAgent.app from the SwiftPM package.
#
# There is no Xcode on the target machine — Command Line Tools only — so this
# does by hand what an Xcode app target would do: compile, lay out the bundle,
# generate the icon, and ad-hoc sign.
#
# Usage: Scripts/bundle.sh [debug|release]

set -euo pipefail

CONFIGURATION="${1:-release}"
PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${PACKAGE_DIR}/.build/${CONFIGURATION}"
APP_NAME="FrontierAgent"
APP_BUNDLE="${PACKAGE_DIR}/${APP_NAME}.app"
EXECUTABLE_NAME="FrontierAgentApp"

cd "${PACKAGE_DIR}"

echo "==> Building (${CONFIGURATION}, arm64)"
# --arch arm64 is explicit: the deliverable must be native on Apple silicon, and
# a universal or x86_64 slice would run under Rosetta.
swift build -c "${CONFIGURATION}" --arch arm64

echo "==> Generating icon"
ICONSET="${PACKAGE_DIR}/.build/AppIcon.iconset"
rm -rf "${ICONSET}"
swift run -c "${CONFIGURATION}" --arch arm64 IconGen "${ICONSET}" >/dev/null
mkdir -p "${PACKAGE_DIR}/Resources"
iconutil -c icns "${ICONSET}" -o "${PACKAGE_DIR}/Resources/AppIcon.icns"

echo "==> Assembling ${APP_NAME}.app"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BUILD_DIR}/${EXECUTABLE_NAME}" "${APP_BUNDLE}/Contents/MacOS/"
cp "${PACKAGE_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/"
cp "${PACKAGE_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/"

# PkgInfo is legacy but cheap, and some Finder paths still read it.
printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

echo "==> Validating"
plutil -lint "${APP_BUNDLE}/Contents/Info.plist"

ARCHITECTURES="$(lipo -archs "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE_NAME}")"
echo "    architectures: ${ARCHITECTURES}"
if [[ "${ARCHITECTURES}" != "arm64" ]]; then
  echo "    ERROR: expected arm64 only, got '${ARCHITECTURES}'" >&2
  exit 1
fi

echo "==> Signing (ad-hoc)"
# Ad-hoc is enough to run locally and to satisfy the hardened-runtime checks the
# system applies to a locally built app. Distribution would need a Developer ID
# and notarisation, which is out of scope for a local tool.
#
# Debug builds additionally get `get-task-allow`, without which the app is a
# restricted process and `leaks`/`heap`/`malloc_history` cannot read its memory —
# they then report unresolvable framework allocations as leaks, making the output
# useless. Release builds never get it: it would let any process inspect the app.
if [[ "${CONFIGURATION}" == "debug" ]]; then
  echo "    (debug: granting get-task-allow so leaks/heap can introspect)"
  codesign --force --sign - --timestamp=none \
    --entitlements "${PACKAGE_DIR}/Resources/debug.entitlements" \
    "${APP_BUNDLE}"
else
  codesign --force --sign - --timestamp=none "${APP_BUNDLE}"
fi
codesign --verify --deep --strict "${APP_BUNDLE}"

echo ""
echo "Built ${APP_BUNDLE}"
echo "Run it with: open '${APP_BUNDLE}'"
