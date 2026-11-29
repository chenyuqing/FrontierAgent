#!/usr/bin/env bash
# Builds FrontierAgent.app from the SwiftPM package.
#
# Assemble a SwiftPM executable into a native app using Xcode or compatible
# Command Line Tools. Public builds currently use an ad-hoc signature.
#
# Usage: Scripts/bundle.sh [debug|release]

set -euo pipefail

CONFIGURATION="${1:-release}"
case "${CONFIGURATION}" in debug|release) ;; *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;; esac
PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPOSITORY_DIR="$(cd "${PACKAGE_DIR}/.." && pwd)"
APP_NAME="FrontierAgent"
APP_BUNDLE="${PACKAGE_DIR}/${APP_NAME}.app"
EXECUTABLE_NAME="FrontierAgentApp"

cd "${PACKAGE_DIR}"

echo "==> Building (${CONFIGURATION}, arm64)"
# --arch arm64 is explicit: the deliverable must be native on Apple silicon, and
# a universal or x86_64 slice would run under Rosetta.
swift build -c "${CONFIGURATION}" --arch arm64 --product "${EXECUTABLE_NAME}" \
  -Xswiftc -debug-prefix-map -Xswiftc "${REPOSITORY_DIR}=." \
  -Xswiftc -file-prefix-map -Xswiftc "${REPOSITORY_DIR}=."
BUILD_DIR="$(swift build -c "${CONFIGURATION}" --arch arm64 --show-bin-path)"

echo "==> Generating icon"
ICONSET="${PACKAGE_DIR}/.build/AppIcon.iconset"
rm -rf "${ICONSET}"
mkdir -p "${ICONSET}"
# Use the same user-provided dog artwork as the mobile apps.
ICON_SOURCE="${REPOSITORY_DIR}/iosapp/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
for points in 16 32 128 256 512; do
  sips -z "${points}" "${points}" "${ICON_SOURCE}" \
    --out "${ICONSET}/icon_${points}x${points}.png" >/dev/null
  pixels=$((points * 2))
  sips -z "${pixels}" "${pixels}" "${ICON_SOURCE}" \
    --out "${ICONSET}/icon_${points}x${points}@2x.png" >/dev/null
done
mkdir -p "${PACKAGE_DIR}/Resources"
iconutil -c icns "${ICONSET}" -o "${PACKAGE_DIR}/Resources/AppIcon.icns"

echo "==> Assembling ${APP_NAME}.app"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BUILD_DIR}/${EXECUTABLE_NAME}" "${APP_BUNDLE}/Contents/MacOS/"
if [[ "${CONFIGURATION}" == "release" ]]; then
  strip -S "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE_NAME}"
fi
for resource in "${BUILD_DIR}"/*.bundle; do
  [[ -d "${resource}" ]] && cp -R "${resource}" "${APP_BUNDLE}/Contents/Resources/"
done
cp "${PACKAGE_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/"
cp "${PACKAGE_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/"
cp "${REPOSITORY_DIR}/LICENSE" "${REPOSITORY_DIR}/NOTICE" \
  "${PACKAGE_DIR}/Resources/INSTALL.txt" "${APP_BUNDLE}/Contents/Resources/"
SOURCE_REVISION="$(git -C "${REPOSITORY_DIR}" rev-parse HEAD 2>/dev/null || printf 'unavailable (source archive)')"
SOURCE_STATE="unknown"
if [[ "${SOURCE_REVISION}" != "unavailable (source archive)" ]]; then
  SOURCE_STATE="clean"
  if ! git -C "${REPOSITORY_DIR}" diff --quiet HEAD --; then SOURCE_STATE="modified"; fi
fi
printf 'Repository: https://github.com/chenyuqing/FrontierAgent\nCommit: %s\nWorking tree: %s\n' \
  "${SOURCE_REVISION}" "${SOURCE_STATE}" > "${APP_BUNDLE}/Contents/Resources/SOURCE.txt"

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
# Ad-hoc signing provides local code integrity, not a trusted publisher identity
# or Apple notarisation. Downloaded builds may be blocked by Gatekeeper.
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
