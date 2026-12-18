#!/bin/zsh
# Renders the importer's views from the preview fixtures to PNG files, without
# opening a window: the window, the full run in .md / diff / json, the import
# line, settings, the publish sheet, the editor and an empty run.
#
# Usage: ./macos/Build/render_ui_snapshots.sh [output directory] [scale]
# Default output: macos/.build/ui-snapshots, scale 2. The app's Info.plist is
# embedded in the tool, so Settings shows the app's version.
set -euo pipefail
setopt null_glob

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${MACOS_DIR}/.build/ui-snapshot-tool"
MODULE_CACHE="${BUILD_DIR}/module-cache"
OUTPUT_DIR="${1:-${MACOS_DIR}/.build/ui-snapshots}"
SCALE="${2:-2}"

mkdir -p "${BUILD_DIR}" "${MODULE_CACHE}" "${OUTPUT_DIR}"

SOURCE_FILES=()
for source in "${MACOS_DIR}"/App/*.swift; do
  case "${source:t}" in
    main.swift|ApplicationLifecycle.swift) ;;
    *) SOURCE_FILES+=("${source}") ;;
  esac
done
SOURCE_FILES+=("${MACOS_DIR}"/Shared/*.swift "${MACOS_DIR}/AppPreviews/PreviewHelper.swift" "${MACOS_DIR}"/AppSnapshots/*.swift)

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
echo "Compiling the snapshot tool..."
xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -sdk "${SDK_PATH}" \
  -module-cache-path "${MODULE_CACHE}" \
  -framework SwiftUI \
  -framework AppKit \
  -framework Security \
  "${SOURCE_FILES[@]}" \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "${MACOS_DIR}/App/Info.plist" \
  -o "${BUILD_DIR}/ImporterSnapshots"

"${BUILD_DIR}/ImporterSnapshots" "${MACOS_DIR}/AppPreviews/fixtures.json" "${MACOS_DIR}/Fonts" "${OUTPUT_DIR}" "${SCALE}"
echo "Snapshots in ${OUTPUT_DIR}"
