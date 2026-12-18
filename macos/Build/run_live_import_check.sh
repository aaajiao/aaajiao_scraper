#!/bin/zsh
set -euo pipefail
setopt null_glob

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${MACOS_DIR}/.." && pwd)"
BUILD_PYTHON="${REPO_ROOT}/.venv/bin/python"

APP_NAME="aaajiao Importer"
APP_BUNDLE="${REPO_ROOT}/dist/${APP_NAME}.app"
HELPER_BIN="${APP_BUNDLE}/Contents/MacOS/AaajiaoHelper"
TARGET_URL="${1:-https://eventstructure.com/Guard-I}"

if [[ ! -x "${HELPER_BIN}" ]]; then
  echo "Bundled helper bridge not found at ${HELPER_BIN}" >&2
  echo "Build the app first with ./macos/Build/build_local_app.sh" >&2
  exit 1
fi

# OPENAI_API_KEY is optional: without it, submitManualURL still performs a real fetch of
# TARGET_URL and exercises the helper's AI-unavailable fallback, which should land the
# record in needs_review -- one of the two paths RELEASE_CHECKLIST.md's "Optional live
# validation" step expects. Set the key to also exercise the real OpenAI validation call.
OPENAI_API_KEY="${OPENAI_API_KEY:-}"
if [[ -z "${OPENAI_API_KEY}" ]]; then
  echo "OPENAI_API_KEY not set: checking the no-key fallback (expect needs_review)."
else
  echo "OPENAI_API_KEY set: checking the live AI validation path."
fi

OPENAI_MODEL="${OPENAI_MODEL:-gpt-6-luna}"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/aaajiao_live_import.XXXXXX")"
WORKSPACE_ROOT="${TMP_ROOT}/workspace"
SUBMIT_JSON="${TMP_ROOT}/submit.json"
OVERVIEW_JSON="${TMP_ROOT}/overview.json"

cleanup() {
  rm -rf "${TMP_ROOT}"
}
trap cleanup EXIT

echo "Running live import check for ${TARGET_URL}..."
AAAJIAO_IMPORTER_WORKSPACE_ROOT="${WORKSPACE_ROOT}" \
AAAJIAO_REPO_ROOT="${REPO_ROOT}" \
OPENAI_API_KEY="${OPENAI_API_KEY}" \
OPENAI_MODEL="${OPENAI_MODEL}" \
"${HELPER_BIN}" submitManualURL --url "${TARGET_URL}" > "${SUBMIT_JSON}"

AAAJIAO_IMPORTER_WORKSPACE_ROOT="${WORKSPACE_ROOT}" \
AAAJIAO_REPO_ROOT="${REPO_ROOT}" \
OPENAI_API_KEY="${OPENAI_API_KEY}" \
OPENAI_MODEL="${OPENAI_MODEL}" \
"${HELPER_BIN}" listPendingRecords > "${OVERVIEW_JSON}"

export SUBMIT_JSON OVERVIEW_JSON TARGET_URL OPENAI_MODEL
export HAS_OPENAI_KEY="$([[ -n "${OPENAI_API_KEY}" ]] && echo 1 || echo 0)"
"${BUILD_PYTHON}" - <<'PY'
import json
import os
from pathlib import Path

submit = json.loads(Path(os.environ["SUBMIT_JSON"]).read_text(encoding="utf-8"))
overview = json.loads(Path(os.environ["OVERVIEW_JSON"]).read_text(encoding="utf-8"))
target_url = os.environ["TARGET_URL"]
openai_model = os.environ["OPENAI_MODEL"]
has_key = os.environ["HAS_OPENAI_KEY"] == "1"

assert submit["url"] == target_url, submit
pending = overview["pending_records"]
assert pending, overview
record = pending[0]

if has_key:
    assert overview["settings"]["openai_model"] == openai_model, overview
    if record["error_message"]:
        assert "400 Client Error" not in record["error_message"], record
else:
    assert overview["settings"]["has_openai_key"] is False, overview
    assert record["status"] == "needs_review", record
    assert record["error_message"] and "OPENAI_API_KEY" in record["error_message"], record

print(json.dumps({
    "url": record["url"],
    "status": record["status"],
    "page_type": record["page_type"],
    "confidence": record["confidence"],
    "title": record["title"],
    "error_message": record["error_message"],
    "openai_model": overview["settings"]["openai_model"],
    "has_openai_key": has_key,
}, ensure_ascii=False, indent=2))
PY
