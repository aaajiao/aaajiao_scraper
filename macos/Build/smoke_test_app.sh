#!/bin/zsh
set -euo pipefail
setopt null_glob

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${MACOS_DIR}/.." && pwd)"
BUILD_PYTHON="${REPO_ROOT}/.venv/bin/python"

APP_NAME="aaajiao Importer"
APP_BUNDLE="${REPO_ROOT}/dist/${APP_NAME}.app"
APP_RESOURCES="${APP_BUNDLE}/Contents/Resources"
APP_BINARY="${APP_BUNDLE}/Contents/MacOS/AaajiaoImporter"
HELPER_BIN="${APP_BUNDLE}/Contents/MacOS/AaajiaoHelper"
INFO_PLIST="${APP_BUNDLE}/Contents/Info.plist"
ICON_FILE="${APP_RESOURCES}/jiaozip.icns"

if [[ ! -x "${HELPER_BIN}" ]]; then
  echo "Bundled helper bridge not found at ${HELPER_BIN}" >&2
  exit 1
fi

if [[ ! -x "${APP_BINARY}" ]]; then
  echo "App binary not found at ${APP_BINARY}" >&2
  exit 1
fi

if [[ ! -f "${ICON_FILE}" ]]; then
  echo "Bundled icon not found at ${ICON_FILE}" >&2
  exit 1
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/aaajiao_importer_smoke.XXXXXX")"
WORKSPACE_ROOT="${TMP_ROOT}/workspace"
BASELINE_REMOTE="${TMP_ROOT}/baseline.git"
BOOTSTRAP_JSON="${TMP_ROOT}/bootstrap.json"
OVERVIEW_JSON="${TMP_ROOT}/overview.json"

cleanup() {
  rm -rf "${TMP_ROOT}"
}
trap cleanup EXIT

echo "Checking the packaged runtime and relocated helper..."
RELOCATED_APP="${TMP_ROOT}/Moved App/aaajiao Importer.app"
mkdir -p "${RELOCATED_APP:h}"
/usr/bin/ditto "${APP_BUNDLE}" "${RELOCATED_APP}"
APP_RESOURCES="${RELOCATED_APP}/Contents/Resources"
APP_BINARY="${RELOCATED_APP}/Contents/MacOS/AaajiaoImporter"
HELPER_BIN="${RELOCATED_APP}/Contents/MacOS/AaajiaoHelper"
INFO_PLIST="${RELOCATED_APP}/Contents/Info.plist"
"${BUILD_PYTHON}" "${SCRIPT_DIR}/verify_python_runtime.py" "${APP_RESOURCES}/python_runtime" --app "${RELOCATED_APP}"
codesign --verify --deep --strict "${RELOCATED_APP}"

echo "Running helper smoke tests..."
git clone --quiet --bare "${REPO_ROOT}" "${BASELINE_REMOTE}"
BASELINE_BRANCH="$(git -C "${REPO_ROOT}" branch --show-current)"
AAAJIAO_IMPORTER_WORKSPACE_ROOT="${WORKSPACE_ROOT}" \
AAAJIAO_REPO_ROOT="${REPO_ROOT}" \
AAAJIAO_IMPORTER_BASELINE_REMOTE_URL="${BASELINE_REMOTE}" \
AAAJIAO_IMPORTER_BASELINE_REMOTE_BRANCH="${BASELINE_BRANCH}" \
PYTHONHOME="/invalid/outside/python-home" \
PYTHONEXECUTABLE="/invalid/outside/python" \
PYTHONPATH="/invalid/outside/packages" \
"${HELPER_BIN}" bootstrapWorkspace > "${BOOTSTRAP_JSON}"

AAAJIAO_IMPORTER_WORKSPACE_ROOT="${WORKSPACE_ROOT}" \
AAAJIAO_REPO_ROOT="${REPO_ROOT}" \
AAAJIAO_IMPORTER_BASELINE_REMOTE_URL="${BASELINE_REMOTE}" \
AAAJIAO_IMPORTER_BASELINE_REMOTE_BRANCH="${BASELINE_BRANCH}" \
"${HELPER_BIN}" overview > "${OVERVIEW_JSON}"

export BOOTSTRAP_JSON OVERVIEW_JSON WORKSPACE_ROOT INFO_PLIST APP_BINARY
"${BUILD_PYTHON}" - <<'PY'
import json
import os
import plistlib
from pathlib import Path

bootstrap = json.loads(Path(os.environ["BOOTSTRAP_JSON"]).read_text(encoding="utf-8"))
overview = json.loads(Path(os.environ["OVERVIEW_JSON"]).read_text(encoding="utf-8"))
workspace_root = Path(os.environ["WORKSPACE_ROOT"])
workspace_manifest = json.loads((workspace_root / "workspace_manifest.json").read_text(encoding="utf-8"))
info_plist = plistlib.loads(Path(os.environ["INFO_PLIST"]).read_bytes())
binary_data = Path(os.environ["APP_BINARY"]).read_bytes()

assert bootstrap["status"] in {"initialized_synced", "baseline_synced"}, bootstrap
assert overview["settings"]["workspace_path"] == str(workspace_root), overview
assert overview["settings"]["openai_model"] == "gpt-6-luna", overview
assert overview["settings"]["openai_model_source"] == "default", overview
assert workspace_manifest["workspace_status"] in {"ready", "seed_version_mismatch"}, workspace_manifest
assert workspace_manifest["baseline_status"] == "synced", workspace_manifest
assert workspace_manifest["baseline_commit"], workspace_manifest
assert (workspace_root / "aaajiao_works.json").exists()
assert (workspace_root / "aaajiao_portfolio.md").exists()
assert info_plist["CFBundleIconFile"] == "jiaozip", info_plist
assert b"Settings" in binary_data, "Settings entry missing from app binary"
assert b"Quit aaajiao Importer" in binary_data, "Quit entry missing from app binary"
PY

codesign --verify --deep --strict "${RELOCATED_APP}"
echo "Smoke test passed"
