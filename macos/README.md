# aaajiao Importer for macOS

This directory contains the local-only macOS importer app and its bundled Python engine.

The distributed app requires an Apple Silicon Mac running macOS 14 or later. The app
keeps this deployment minimum while its bundled runtime is checked against it. Local release builds are ad-hoc signed and are not
notarized by Apple.

The repository now has two parallel product surfaces:

- `portfolio_scraper/` for the Python scraper product line
- `macos/` for the importer app

The importer publishes the same two shared artifacts the rest of the repo uses:

- `aaajiao_works.json`
- `aaajiao_portfolio.md`

At build time, `prepare_seed.sh` copies:

- `portfolio_scraper/scraper/` into the bundled Python snapshot
- `.cache/` into the seed cache, or seeds an empty cache directory if `.cache/` doesn't
  exist yet (it's gitignored, so a fresh clone has none to copy)
- root `aaajiao_works.json`
- root `aaajiao_portfolio.md`

At runtime the app initializes a workspace under
`~/Library/Application Support/AaajiaoImporter/workspace` and performs all processing there.
Applying accepted changes does **not** write into this repository checkout. The helper
instead clones this checkout's configured `origin` remote into a managed temporary clone
under the workspace, commits the updated `aaajiao_works.json` / `aaajiao_portfolio.md`
there, and pushes straight to `origin/<baseline branch>` (`main` by default, override with
`AAAJIAO_IMPORTER_BASELINE_REMOTE_BRANCH`). Before pushing it verifies that this checkout's
current branch and its upstream both resolve to the baseline branch and that the remote is
reachable; apply fails with a clear error instead of silently publishing to the wrong
branch otherwise. Because the push never touches this working tree, run `git pull` here
afterward to see the new commit locally.

Publishing reads the latest remote data and reapplies only accepted records. Each record
keeps the baseline it was reviewed against; a conflicting remote edit to the same artwork
stops publication and leaves the review queue intact. Unrelated remote additions and edits
are preserved. Output generation and validation happen in the managed clone, and the local
workspace baseline is updated only after a confirmed push. A failed or discarded apply
cannot leak its proposed records into another batch. A durable publish receipt distinguishes
a confirmed publication from local cleanup errors, which are returned as warnings with the
published commit SHA.

Both output files follow the website's displayed project order. Before generating a
dry-run or publishing, the helper reads the complete Cargo project index and checks its
thumbnail IDs against the homepage's ordered project list. It then applies that order
to the merged data once: JSON and Markdown use the same sequence, and Markdown keeps
each artwork's year field without regrouping the document by year. Existing records
absent from the website remain at the end in their previous relative order; no record
is removed by sorting. An unavailable or incomplete index stops publication and leaves
the accepted review results available for retry.

`applyAcceptedRecords --dry-run` writes the proposed artifacts into
`workspace/apply_previews/batch-<id>/` and returns `staging_path`; it does not replace the
workspace baseline or publish anything. Failed imports remain available for `retryRecord`
in their original batch. A partial publication keeps failed and unreviewed records in the
same queue. Incremental discovery checkpoints URLs only after publication, so cancellation
cannot hide URLs that had not yet been processed; unresolved queue entries are not duplicated
by subsequent syncs.

App upgrades refresh the bundled scraper code without replacing valid workspace data,
incremental sitemap checkpoints, or publication receipts. Those are durable user state;
only an explicit Reset starts a fresh workspace. If GitHub cannot be reached, an existing
valid published baseline is kept and reported as `cached_fallback`, with its commit and
timestamp intact, rather than being replaced with an older bundled snapshot.
Code refresh also applies when reviews are pending, so existing reviews use the updated
output logic; their saved baselines, edits, acceptance state, and sync checkpoints remain
intact, and the data baseline is still not refreshed while review work is pending.

Incremental checks also compare the effective merged artwork fields against the published
baseline. A validated result that would change no artwork fields is not queued again; its
observed sitemap version is acknowledged directly. A changed sitemap timestamp still causes
inspection, and real field changes, failed imports, and unvalidated results remain for
review. Manual URL imports and retries remain explicit inspection paths, even when their
artwork fields have not changed.

## Current flow

1. Bootstrap a dedicated workspace from bundled seed data, then refresh the data baseline from GitHub.
2. Choose **Check for Updates** to find new/changed website pages, or **Import URL…** for one artwork.
3. Review artwork details and changes, edit as needed, then **Accept**. Acceptance saves a local review decision.
4. Choose **Publish…**, check the included artworks, then explicitly confirm the push to `origin/<baseline
   branch>` (pull locally afterward to pick up the new commit in this checkout).

## Validation model

AI validation is split into two stages:

1. OpenAI returns a strict structured record schema for `artwork / exhibition / unknown`.
2. The local helper re-validates slug/title consistency, type-as-title mistakes, contamination signals, and required-field completeness before a record can reach `ready_for_review`.

Before that, every materials, size, duration, description and Chinese title value is checked
against the text of the work's own page (`value_is_supported` and `title_cn_is_supported` in
`scraper/basic.py`). A value the page does not hold, such as a summary or translation written
by the Firecrawl extraction or the validation model, is replaced by the local parser's value
or left empty, and an empty value never overwrites the published one. The extraction cache
is kept: a record cached before the check is checked against its page the first time it is
read (one page request, no Firecrawl credits) and saved back checked. A published description
that is still on the page is not replaced by a shorter proposal it already contains, such as a
cached description cut at links before the parser fix. The bundled snapshot only gets these
checks, and other scraper fixes, when the app is rebuilt.

The app exposes `gpt-6-luna` and `gpt-5.4-mini` as built-in model presets, with `gpt-6-luna`
the default since 0.5.0: OpenAI shuts `gpt-4.1`, the earlier default, down in the API on
2027-01-14 and names `gpt-6-luna` as its replacement. A custom model name can still be
entered in Settings. Local preferences saved with `gpt-4.1` are migrated to `gpt-6-luna`, and
those saved with the retired `gpt-5.1` preset to `gpt-5.4-mini`, when loaded. `gpt-6-luna`
reasons at `medium` by default; the helper asks it for `reasoning_effort: none`, since the
check copies values from the page, and leaves every other model at its default.

The app version is read from the bundle `Info.plist` and shown in both Settings and the menu
bar menu, so release builds should bump `CFBundleShortVersionString` and `CFBundleVersion`
before packaging.

## Command surface

- `bootstrapWorkspace`
- `resetWorkspace`
- `refreshWorkspaceBaseline`
- `startIncrementalSync`
- `submitManualURL`
- `listPendingRecords`
- `acceptRecord`
- `rejectRecord`
- `retryRecord`
- `updateRecord`
- `validateOpenAIKey`
- `getApplyPreview`
- `applyAcceptedRecords`

Helper commands run in an isolated process group. A timeout terminates and reaps the
execution process before the app releases its busy state; imports and site syncs also
support cancellation. Publication cannot be cancelled through the app. Import completion
messages distinguish successful, review-required, and failed results, and each publication
request runs a fresh preflight so a repaired Git configuration can be retried immediately.
Quitting during an import cancels it and waits for termination; quitting during publication
waits for the confirmed result before closing the app.

OpenAI access is checked before a new import creates a batch or fetches artwork pages.
An invalid key stops the operation immediately and opens a clear recovery path through
Settings. The Settings **Check API Key** button checks the draft key without saving it or
creating a review run. A saved key is shown as saved, not as verified. The check uses the
official [list-models endpoint](https://developers.openai.com/api/reference/python/resources/models/methods/list);
success confirms account access, while model-specific permissions are checked by the actual
validation request. Restricted keys without model-list permission are marked unverified and
can still attempt validation. Connection/service failures stop automatic imports before
scraping and are distinguished from invalid credentials.

If authentication fails after the initial check, the current extraction is kept as a failed,
retryable record and the remaining batch stops. Old review records containing authentication
errors can also be retried in place. Credential errors shown in the app and error history
omit API-key fragments. OpenAI requests reuse a session and use a five-second connection
timeout separately from the 120-second validation response timeout.

## Review interface

Launching the app opens the Importer window. Its menu bar entry remains available when
the window is closed.

The whole window is set in the website's language, as one document. There is no sidebar,
toolbar or icon: everything is text on the paper tone `#F5F3EE` (`#0E0E0E` in dark mode),
in DM Mono for the wordmark, titles, labels and actions and IBM Plex Sans for running
text, with one blue, `#0046FF` (`#4D7FFF`), for what moves a work on. The fonts are bundled
from `macos/Fonts/` (SIL Open Font License) and registered with `ATSApplicationFontsPath`;
see `macos/Fonts/README.md`. Colours and controls are in `App/SiteStyle.swift`. Alerts,
confirmation dialogs and menus stay native macOS.

![The importer window: a run as one document, in the `.md` reading](Screenshots/run-light.png)

![The same window in dark mode](Screenshots/run-dark.png)

The header is the site's: the `aaajiao` wordmark with three tabs, `.md`, `diff` and
`json`, three readings of the same results, as the site has `.md`, `curl`, `bin` and
`skill`. They change how each result of the run is shown, so while the run has no
results (after publishing, or a check that found nothing) they are faint, none of them
chosen, and cannot be clicked. Beneath it: the run's number and kind. At the right: **check site** (import new
and changed works from the website), **import url** (one page) and **publish N →**, which
uploads the accepted works to GitHub.

**import url** opens a command line under the header, `$ import https://…`, in the code
tone; Return imports, Escape cancels. While the importer works, one line under the header
says what it is doing, with a one-point blue rule for progress, the page being read and
**stop**. Stopping leaves completed work available for review. Errors and the missing key
are said on the same line, with **settings** beside them.

Then the contents, set like the site's year index: the filters `all`, `review`,
`accepted` and `failed` with their counts raised beside them, the search, the published
data this run compares with (its commit, linked), the key's state, **settings** and
**discard run…**; the workspace's recent runs (when there is more than one), each with its
number of results raised beside it; and every title of the run grouped by status. An
update's title carries the number of fields it changes, a new work `new`.

Every result follows, one after another, as the site sets a work: a quiet line saying
what it is (new, update, no change, failed; confidence; page-check notes), its actions as
words at the right (**accept** in blue, **edit**, **remove**, **page ↗**; **retry** for a
failed import), the title over a rule, then the reading the header asks for. Clicking a
result selects it (a blue rule in the margin); the keyboard commands act on the selection,
and accepting moves the selection, and the document, to the next result to review.

- **`.md`** shows the work as aaajiao.md lays it out (the site's `workToMarkdown` order and
  labels: Year, Type, Materials, Size, Duration, Credits, Video, URL, 中文描述,
  Description, then 图片), from the same values the publication uses. On an update, removed
  words are struck through and added words are blue, in place. Latin text is compared word
  by word, Chinese character by character; a rewrite of more than 1.5 million token pairs
  is shown as replaced whole. Old records without a baseline snapshot are shown without
  marks.
- **`diff`** lists only the changed fields, as `−` and `+` lines; an image list has one
  line per image taken out or put in, and the number that stay.
- **`json`** shows the fields as they will be written to `aaajiao_works.json`, coloured like
  the site's curl tab.

![The `diff` reading](Screenshots/diff.png)

![The `json` reading](Screenshots/json.png)

When the page check removes a value (it is not on the work's page), the helper records it
in `page_check_json` and the review shows it struck through under its field, with whether
the page's own text replaced it. The notes describe the review only; they are never
published. Records imported before this note existed show none.

Image thumbnails are decoded at no more than 400 pixels instead of at the originals' 2,000
to 5,000; the files are still downloaded whole. **edit** opens the editor, which saves
corrections to the review database only and returns an accepted result to `needs_review`.
When a record holds the same list in `images` and `high_res_images`, as the scraper writes
them, the editor shows one image field and saves the edit to both. Explicit corrections
can shorten or clear text and remove images; they are preserved exactly when the result is
subsequently accepted and published. The source URL remains the record's fixed identity.

**publish** first shows the publication as a commit: `N works → owner/repo · branch`, each
work with `+` (new) or `~` (update), and the files it writes. Failed and unreviewed results
remain in the run after a partial publication. When a run is empty the window says what to
do next: the first time, the three steps; after a check that found nothing, that nothing
changed; after a publication, its counts and a link to the commit. Secondary workspace
actions are in the Actions menu.

| Publish | Edit | Settings |
| --- | --- | --- |
| ![The publish sheet](Screenshots/publish.png) | ![The editor](Screenshots/editor.png) | ![Settings](Screenshots/settings.png) |

The screenshots are drawn from the preview fixtures by `render_ui_snapshots.sh` (below).

Keyboard commands: `⌘N` import URL, `⇧⌘I` check the site, `⌘R` reload, `⌘Return` accept,
`⌥⌘]` next work to review, `⌘E` edit, `⇧⌘R` retry, `⌘⌫` remove, `⇧⌘P` publish, `⌘F` search
and `⌘,` settings. Editing uses native text controls and supports their standard selection,
copy/paste, and undo behavior.

Build the isolated native preview with `./macos/Build/build_ui_preview.sh`. It runs the
production views and model with an in-memory helper and preferences, allowing review-flow
and appearance checks without using Keychain, the real workspace, or GitHub. See
[`AppPreviews/README.md`](AppPreviews/README.md).

`./macos/Build/render_ui_snapshots.sh [directory] [scale]` draws the same views from the
preview fixtures into PNG files without opening a window: the window in each reading, the
whole run in each reading, a narrow window and the import line, and in light and dark the
window, the diff and json readings, settings, the publish sheet, the editor and an empty run (default
`macos/.build/ui-snapshots`, scale 2). The screenshots in `macos/Screenshots/` are
copies of `run-light`, `run-dark`, `diff`, `json`, `publish-light`, `editor-light` and
`settings-light`.

## Build scripts

```bash
./macos/Build/refresh_wheelhouse.sh
./macos/Build/verify_wheelhouse.sh
./macos/Build/prepare_seed.sh
./macos/Build/run_app_tests.sh
./macos/Build/build_local_app.sh
./macos/Build/smoke_test_app.sh
./macos/Build/run_acceptance_checks.sh
./macos/Build/run_git_transaction_checks.sh
./macos/Build/run_live_import_check.sh
./macos/Build/check_repo_apply_prereqs.sh
./macos/Build/release_preflight.sh
```

`release_preflight.sh` chains the scripts above (offline dependencies, app tests, build,
acceptance checks, git transaction checks, optional live check, final repo preflight) in
the order `RELEASE_CHECKLIST.md` documents, so a release can be preflighted with one
command instead of running each step by hand. It runs `run_live_import_check.sh` only when
`OPENAI_API_KEY` is set (pass `--skip-live` to silence the reminder otherwise). It adds no
validation of its own -- the handful of checklist steps it can't automate (freezing inputs,
eyeballing the seed manifest and `.app` bundle, a final `git status`) still need a human pass.

Release checklist:

```bash
open macos/Build/RELEASE_CHECKLIST.md
```

`prepare_seed.sh` regenerates `macos/Seed/seed_manifest.json` on every run (timestamp, HEAD
commit, dirty-state). It's a build artifact, not a source file: `macos/.gitignore` excludes
it so a `prepare_seed.sh`/`build_local_app.sh` run never leaves it as an uncommitted diff.
Treat its `source_commit` field as "what this seed snapshot was built from," not as a
version-controlled record to keep in sync.
At runtime the helper writes `workspace_manifest.json` into the local workspace and validates
the bundled seed version before reusing the workspace. The manifest also records the latest
GitHub baseline status, commit, and fallback error details for the workspace data files.

`wheelhouse_requirements.txt` is the pinned runtime dependency lock for the bundled Python
environment. `refresh_wheelhouse.sh` downloads wheels into `macos/Vendor/wheelhouse/`, and
`verify_wheelhouse.sh` proves that the wheelhouse can satisfy an offline install.

The app uses **CPython 3.15.2**; the repository development environment accepts any
CPython 3.15.x. The app carries its own standard-GIL arm64 interpreter from
[Astral Python Build Standalone](https://github.com/astral-sh/python-build-standalone/releases/tag/20261026),
not a copy of `.venv`, Homebrew Python, or Xcode's Python framework.
`Build/python_runtime_manifest.json` pins the release URL, SHA-256, Python version,
ABI, executable, and relative package location. `prepare_python_runtime.py` verifies
the archive before extracting it and checks the interpreter identity. Downloads are
cached in `macos/.build/runtime-downloads/`; normal builds reuse the verified archive.
Build utilities use the repository `.venv`; prepare that development environment first.
The first build needs network access for this pinned archive, while dependencies are
installed only from the committed wheelhouse.

`pydantic-core 2.46.5` has no upstream cp315 macOS wheel. Its committed
`cp315-cp315-macosx_11_0_arm64` wheel is compiled from the official PyPI source archive
pinned in `Build/native_wheel_sources.json`, using the standalone interpreter,
the official rustup **1.99.1-aarch64-apple-darwin** toolchain, the installed Xcode C
toolchain, and **maturin 1.16.0** constrained by
`Build/native_build_constraints.txt`. `refresh_wheelhouse.sh` checks the Rust version
and selects that toolchain explicitly; it never changes the user's default Rust.
Install it with `rustup toolchain install 1.99.1 --profile minimal --no-self-update`.
Rust source/cache/toolchain paths are remapped to generic `/build/*` prefixes and
release debug information and symbols are stripped. `verify_wheel_paths.py` scans
every wheel member for local machine paths before a refreshed wheelhouse is accepted.
Generated SBOM references use the pinned official source archive URL instead of the
temporary build directory; dependency and license data remain intact, and `wheel pack`
regenerates RECORD hashes. Runtime preparation also rejects a runtime outside the
repository's `.python-version` series (3.15).
The remaining runtime packages match the tested development
versions; only build tools and GUI-only dependencies are excluded. Ordinary offline
app builds do not need Rust or rebuild this native wheel.
The generated seed manifest records every wheel's SHA-256 and the native build inputs.
Unused wheel command-line launchers with absolute build paths are omitted from the app.

The bridge reads the bundled runtime manifest instead of assuming a Python minor
version or an external installation path. `smoke_test_app.sh` copies the completed
app to a different path containing spaces, runs the helper there with a temporary
workspace and local Git remote, and verifies Python 3.15.2 and the pinned dependencies.
`verify_python_runtime.py` inspects every bundled Mach-O file and RPATH, rejects
non-system external dependencies or escaping symlinks, checks the arm64 architecture,
and ensures deployment targets do not exceed the app's declared minimum. This check
includes native wheels as well as the interpreter, app, and bridge. Building or testing
does not install the app or touch the user's real importer workspace.

The isolated acceptance and Git transaction scripts set
`AAAJIAO_IMPORTER_SITE_ORDER_FILE` to a temporary JSON array of canonical artwork URLs.
This supplies deterministic ordering without contacting the public website. Normal
app runs leave this test override unset and fetch the current website index.

Build locally with:

```bash
./macos/Build/build_local_app.sh
```

The resulting app bundle is written to `dist/aaajiao Importer.app`.
