# macOS Importer Release Checklist

Use this checklist before shipping a new local build of `aaajiao Importer.app`.

For a one-shot run, `./macos/Build/release_preflight.sh` chains the scripts from sections
2-6 below in order (set `OPENAI_API_KEY` beforehand to also include section 5's live-key
path, or pass `--skip-live` to silence the reminder). It is a convenience wrapper around
those same scripts, not a replacement for the checklist itself: section 1's freeze-inputs
step and section 6's file-eyeballing steps (`.app` not staged, `seed_manifest.json`'s
`source_commit`, `python_runtime.mode`, final `git status`) still need a human pass.

## 1. Freeze inputs

- Confirm the repo worktree is clean before producing the final seed manifest.
- Confirm `portfolio_scraper/scraper/` contains the intended Python snapshot for the release build.
- Confirm `aaajiao_works.json` and `aaajiao_portfolio.md` are the intended seed baseline.
- Confirm `macos/Vendor/wheelhouse/` matches `macos/Build/wheelhouse_requirements.txt`.
- Confirm `python_runtime_manifest.json` pins the intended standalone CPython version,
  release URL and SHA-256. The current runtime is standard-GIL arm64 CPython 3.15.2.
- Bump the app version in `macos/App/Info.plist`: `CFBundleShortVersionString` (the
  `vX.Y.Z` tag and release name) and `CFBundleVersion` (the build number, one more than
  the last release). If `portfolio_scraper/scraper/` changed since the last release, bump
  the scraper version too, in `pyproject.toml` and `portfolio_scraper/scraper/version.py`
  together (`test_version.py` checks they agree), and regenerate `aaajiao_portfolio.md`,
  whose header names it.
- Tag the commit the release is built from as `vX.Y.Z`.

## 2. Refresh offline dependencies

```bash
./macos/Build/refresh_wheelhouse.sh
./macos/Build/verify_wheelhouse.sh
```

Expected result:

- All pinned wheels are present in `macos/Vendor/wheelhouse/`
- Offline install verification passes
- Native cp315 wheels import under the pinned standalone interpreter. Refreshing
  `pydantic-core 2.46.5` requires official rustup toolchain 1.99.1 and the Xcode C toolchain; its official
  source hash and maturin 1.16.0 build constraint are recorded in the Build directory.
  A normal app build uses the committed wheel and does not compile it again.
- The wheel member scan rejects user-home, Homebrew, and machine-specific temporary
  paths. Refresh remaps source/cache/toolchain prefixes and strips release debug data;
  it selects the pinned Rust toolchain without changing the system/default Rust.

## 3. Build the app bundle

Run app-side unit tests before packaging:

```bash
./macos/Build/run_app_tests.sh
```

Expected result:

- Model preset selection and migration checks pass
- App DTO decoding and pure app utility checks pass
- AppModel tests cover operation exclusion, failed import feedback, fresh publication
  preflight, cancellation, and publication success followed by a reload failure
- Process tests cover timeout/cancellation, child-process cleanup, and large pipe output
- Invalid OpenAI credentials fail before creating a batch or fetching artwork pages;
  authentication failure during a run preserves one retryable result and stops the rest
- Settings distinguishes saved/unverified/verified credentials and offers Check API Key;
  editing the draft clears stale check results, and errors never display key fragments
- Restricted model-list access and network failures are not labelled as invalid keys
- Review text checks pass: word-level comparison (Latin words, single Chinese characters,
  whole lines for image lists), the website layout of a work, image links listed once, and
  page-check notes

```bash
./macos/Build/build_local_app.sh
```

Expected result:

- `macos/Seed/seed_manifest.json` is regenerated
- `dist/aaajiao Importer.app` is rebuilt and ad-hoc signed
- `Contents/Resources/Fonts` holds the four DM Mono and IBM Plex Sans files and their
  licenses; the window shows them (wordmark, titles, labels and actions monospaced)
- `smoke_test_app.sh` passes automatically
- Smoke uses a relocated copy of the bundle, a temporary workspace, and a local Git
  remote. It confirms Python 3.15.2, exact dependency versions, and helper startup even
  with invalid inherited Python paths. No installed app or real workspace is changed.
- Every Mach-O executable/library has arm64 support, all non-system dependencies and
  RPATHs remain inside the bundle, and all minimum OS versions fit Info.plist.

## 4. Run acceptance checks

```bash
./macos/Build/run_acceptance_checks.sh
./macos/Build/run_git_transaction_checks.sh
```

Expected result:

- Review queue fixture is visible
- `acceptRecord` works
- `getApplyPreview` works
- `applyAcceptedRecords --dry-run` returns `staging_path` containing generated artifacts
  while leaving the workspace baseline unchanged
- `resetWorkspace` recreates the workspace and refreshes the GitHub baseline, or reports a clear seed fallback
- `applyAcceptedRecords` commits and pushes to `origin/<baseline branch>` from a managed
  temporary clone (it never writes to the sandbox checkout itself)
- `applyAcceptedRecords` is rejected with a clear error when the sandbox checkout's
  current branch/upstream doesn't match the baseline branch
- `applyAcceptedRecords` marks the batch failed (with the remote's rejection reason
  recorded) when the push itself is rejected, instead of losing the failure silently
- Concurrent remote additions survive publication; conflicting edits to the reviewed
  artwork stop publication and keep the queue intact
- Failed apply followed by discard cannot contaminate a later batch
- Partial publication keeps failed and unreviewed records in the same queue for retry
- Cancelling before the first result or mid-batch does not checkpoint unprocessed URLs
  or leave an empty batch that blocks baseline refresh
- A confirmed push followed by local cleanup failure reports its SHA and a warning,
  with recovery from the saved publish receipt
- After publishing clears the queue, changing the bundle seed version preserves the
  published files, sitemap checkpoints, and receipts; an identical sitemap returns zero
  new results. A genuinely changed timestamp and changed artwork fields still enter review.
- An offline upgrade keeps the last valid published dataset and commit, reports a cached
  fallback warning, and never silently rolls back to older seed data.
- Validated incremental results with no effective artwork changes do not re-enter review;
  only their observed source version is checkpointed. Changed/unvalidated/failed results
  are not checkpointed before a review decision; manual import and retry remain inspectable.
- Field editing changes only review data and resets acceptance; shortened/cleared fields
  and removed images match both the Changes view and the published output
- New and updated artworks follow the website's displayed order in both JSON and
  Markdown. Verify real Markdown generation, not only a stubbed transaction output.
  Dry-run and final publication use the same sorting path. Unlisted remote artworks
  remain intact and stable; incomplete, duplicate, or failed website indexes prevent
  a push and preserve retryable review results.
- Upgrading with pending reviews refreshes the scraper code while preserving the
  queue, saved baselines, edits, acceptance state, and sitemap checkpoints. A pending
  review still prevents replacing the data baseline from GitHub.

Before packaging a UI change, build `./macos/Build/build_ui_preview.sh` and inspect its
isolated native app, and render `./macos/Build/render_ui_snapshots.sh` to compare the
views without opening it. Check search/status filters, switching runs, accept-and-next,
failed retry, field editing and validation, the publication sheet, image loading/fallback,
and Settings. Check a compact window and both light/dark appearance. The preview uses
in-memory fixtures and never publishes to a real repository.

- At 900 × 620, the header's wordmark, `.md` / `diff` / `json` tabs, **check site**,
  **import url** and **publish** fit on one line, and every result's actions fit beside
  its quiet line without clipping. Hover descriptions include purpose and shortcuts;
  accessible names identify each action. Publish describes its accepted count or why it
  is unavailable.
- Relaunching the app presents the Importer window, while closing it leaves the menu
  bar entry available. The hidden title bar's window buttons do not cover the header,
  and the document scrolls without clipping the header or the status line.
- Check Empty Queue, No Site Updates, and All Accepted preview scenarios; search with no
  matches must differ from a genuinely empty queue. With no results in the run, the
  `.md` / `diff` / `json` tabs are faint, none of them chosen, and cannot be clicked.
- Accepting the last pending artwork exposes the publication step; Review Next reveals
  pending artworks even when a search or status filter had hidden them.
- Publication lists included artworks and returns a count-based confirmation; partial
  publication and local-cleanup warnings do not imply that all review work is finished.
- Import without a key gives a Settings entry point. Settings distinguishes checking the
  draft from saving it, and labels unsaved changes.
- Progress shows the actual helper stage, current URL, completed count, and Stop Import.
  Known STAGE protocol lines never leak into normal helper errors, even without a callback.

## 5. Optional live validation

Run one real import in a temporary workspace. `OPENAI_API_KEY` is optional on this script:
without it, the helper still fetches the URL for real and takes its AI-unavailable
fallback path.

```bash
./macos/Build/run_live_import_check.sh                 # no-key path
OPENAI_API_KEY=... ./macos/Build/run_live_import_check.sh  # live AI validation path
```

Expected result:

- Without `OPENAI_API_KEY`, the record lands in `needs_review` with an "AI unavailable:
  missing OPENAI_API_KEY" error message
- With `OPENAI_API_KEY`, the record should either reach `ready_for_review` or return a clear local rejection reason

## 6. Final release sanity checks

- Confirm `.app` bundle is not staged for git
- Run `./macos/Build/check_repo_apply_prereqs.sh` (checks branch/upstream/remote
  reachability for the eventual push, not worktree cleanliness -- a real apply publishes
  through a managed clone and never reads or writes this worktree)
- Confirm the freshly regenerated `macos/Seed/seed_manifest.json` shows the intended
  `source_commit`; it's a gitignored build artifact rebuilt by `prepare_seed.sh` on every
  run, so there is nothing to `git add` for it
- Confirm `python_runtime.mode` is `standalone_wheelhouse`, and its version, ABI,
  release URL and SHA-256 match `Build/python_runtime_manifest.json`.
- Confirm `LSMinimumSystemVersion` and release requirements cover the minimum macOS
  version of every bundled executable and library. Inspect Mach-O build versions with
  `xcrun vtool -show-build`; `verify_python_runtime.py` checks every bundled native file
  automatically. The app retains its macOS 14 deployment contract.
- Confirm the repo is clean after the final commit
