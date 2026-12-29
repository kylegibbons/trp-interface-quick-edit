# TRP Quick Edit

TRP Quick Edit is a Flutter Web interface for Trunk Recorder Pro. It is served as a static folder on its own recorder port and uses the recorder's `/api/client.js` for connection state, messages, queries, unit name edits, session checks, recorded call URLs, and audio playback.

The interface requests control access because saving a unit name uses `setUnitName`. It has no runtime requests outside the recorder origin.

## Status

Milestones 1 through 7 from [`docs/implementation-plan.md`](docs/implementation-plan.md) and the UI improvements 3 plan are implemented: the Flutter web scaffold, build script, JS bridge, Dart wrapper, test recorder, browser smoke test, the pure domain layer for unit identity, name resolution, catalogue merging, calls, pagination, timeline layout and snap math, call-length formatting, unit ID formatting and search, unit filtering and sorting, versioned All Units storage preferences, the All Units tab with its virtualised table, explicit-only Name display, pattern-name and last-talkgroup columns, persisted resizable and rearrangeable columns, expandable unit details with talkgroup history and playable recent calls, shared name editor, edit lock, disconnected/access notices and phone-width sheet, the Recent calls tab with completed-call timelines, click/hover tick snapping, shared playback, missing-audio handling, preserved scroll position, pending-call loading with a header Load N Calls button that scrolls to the top and highlights new calls until they leave the rendered list or the next load, 100-call capping until Load older, persisted avoided talkgroups with a searchable dropdown sized to the longest catalogue label, an Avoided: N count dialog with Allow/Clear all actions and add-only pulse, single-line wide call headings with Length/Started metadata and details dialogs, talkgroup labels resolved from tags, catalogue names (including conventional/analog calls) or ids, unit-row ID labels, short-system-name tooltips, timeline end/current time labels, Clear calls with confirmation and stale-response protection, a session-only Hide named calls filter, space-to-pause, edit-sheet pause/resume and Load older pagination, automated Chromium validation of the built UI across save success/error/timeout/disconnect, read-only access and sign-in navigation, playback, Load older, pending/avoid behavior, clear/hide/highlight flows, call details, timeline snapping and reloaded preferences, phone layout, reconnect and same-origin requests, and the release workflow that builds and tests the web folder, packages its archive with standalone screenshots and `SHA256SUMS`, and attests the files.

Product and protocol details are in [`docs/plan.md`](docs/plan.md), [`docs/implementation-plan.md`](docs/implementation-plan.md), [`docs/decisions.md`](docs/decisions.md), and [`docs/api-docs.md`](docs/api-docs.md).

## Requirements

- Flutter 3.47.5 with Dart 3.13.4
- Node 24 for the test recorder and browser smoke test
- Google Chrome or Chromium for the browser smoke test

The Flutter version matches the toolchain checked in `docs/decisions.md`.

## Development

Get Dart dependencies:

```sh
flutter pub get
```

Run static checks and tests:

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
```

Build the interface:

```sh
dart run tool/build_interface.dart
```

The build runs:

```sh
flutter build web --release --no-web-resources-cdn --pwa-strategy=none
```

It copies `web/bridge.js` and the store screenshots into `build/web`, writes `build/web/interface.json`, and checks the output. The generated `interface.json` has id `trp-quick-edit`, name `TRP Quick Edit`, API version `1`, `control` access, MIT license, the repository URL and its screenshot list. The build uses local CanvasKit and font assets, does not register a service worker, and fails if any file is placed under `api/` or `calls/`.

Retake the store screenshots in `web/screenshots/` after UI changes:

```sh
node tool/capture_screenshots.mjs
```

The script serves the built interface with the fixture recorder, drives headless Chrome at desktop and phone widths, and writes the four images listed in `interface.json`. Run the build again afterwards so `build/web` gets the new images.

Run the browser smoke test after building:

```sh
node tool/browser_smoke.mjs
```

The smoke test serves `build/web` from a plain static server with a fixture `TrunkClient`, loads the built app in headless Chrome, and checks the bridge contract plus the built Flutter UI through Chromium: saving with success, protocol error, timeout and disconnect; read-only access and `/signin`; playback, pause, seek, missing audio and switching calls; pending-call loading, scroll-to-top and New highlight/scroll preservation; avoiding talkgroups with the count dialog, per-row Allow, Clear all confirmation, dropdown width stability and reload persistence; short/full system names, single-line wide vs narrow headings, Length/Started labels, call details, analog catalogue talkgroup names, timeline labels/TGID rows/snapping, space-to-pause and edit-sheet pause/resume; Clear calls and Hide named calls; Load older; preferences surviving a reload; phone-width layout and editor sheet; reconnect; local assets; and service worker absence. It records page requests and fails on cross-origin requests.

## Test against a recorder

Build the interface and open it in a browser for manual testing against a recorder that is already running:

```sh
node tool/local_test.mjs http://127.0.0.1:8080
```

The script runs `tool/build_interface.dart` unless `--no-build` is given, serves `build/web` from `http://127.0.0.1:8090/`, and opens the system browser. Its local proxy forwards `/api/`, `/calls/`, `/signin`, `/app/`, and `/.well-known/` to the recorder, including WebSocket connections. The proxy rewrites `Origin` and `Host` to the recorder's origin so the recorder treats the local page as a same-origin page.

Useful options include `--port <port>`, `--host <host>`, `--browser <path>`, and `--no-open` to print the URL without opening a browser. The proxy stays up until `Ctrl+C`.

## Test recorder

Serve the built interface with the fixture recorder:

```sh
PORT=8081 node tool/test_recorder/server.mjs
```

The server serves `build/web`, a fixture `/api/client.js`, `/api/session`, sanitized fixture JSON under `/fixtures/`, and a generated silent WAV under `/calls/`. The fixture client replays the fixtures in `test/fixtures/`, including the `talkgroups` greeting, unit detail answers with `recent`/`tgs`, and filtered `callsQuery` pagination by system and unit. It also includes helpers that simulate dropped connections, reconnects, save errors/timeouts/disconnects, listen access, older call pages, and newly concluded calls. The `extendedHistory` scenario adds a conventional `conv` system with an `Analog Fire` catalogue talkgroup and an analog call without `talkgroup_tag`. The browser smoke test switches these scenarios through the recorder between reloads.

For a manual pass against a live recorder, run `trunk-pro --ui build/web` (or build and install the folder on a recorder port) and test both control and listen access, signed in and signed out. Re-run the checks listed in `docs/decisions.md` under “Milestone 6” before release; the checklist covers cross-browser name broadcasts, duplicate-copy counts, old calls without audio, and recorder restarts.

## Project layout

- `web/`: Flutter web entry files, custom bootstrap, and `bridge.js`
- `lib/api/`: recorder bridge interface, JS interop transport, event and wire models
- `lib/app/`: app controller, shared audio playback controller, theme, app version, and shell
- `lib/domain/`: unit keys and system mapping, name resolution, catalogue merge, calls and pagination, timeline layout, tick and snap math, call formatting, unit ID formatting, unit search/filters/sorting, All Units column definitions, and the editor state machine
- `lib/storage/`: versioned All Units preferences, storage interface, and browser `localStorage` storage
- `lib/features/`: Recent calls with timelines and playback, shared timeline widget, All Units table, shared editor, and connection/access notices
- `tool/build_interface.dart`: production web build and output checks
- `tool/test_recorder/`: fixture recorder server and fixture `TrunkClient`
- `tool/local_test.mjs`: local same-origin proxy for manual testing against a recorder
- `tool/browser_smoke.mjs`: CDP-based browser smoke test
- `tool/capture_screenshots.mjs`: retakes the store screenshots against the fixture recorder
- `test/`: Dart unit and widget tests plus protocol fixtures

## Releasing and listing

Pushing a tag `v<version>` that matches `lib/app/app_version.dart` runs `.github/workflows/release.yml` (based on the [`trunk-interface-template`](https://github.com/TrunkRecorder/trunk-interface-template) release workflow). It checks formatting, analyzes, runs the Dart tests, builds `build/web`, runs the browser smoke test, and then packages the tested build with `.github/package.sh`.

Pushing to the `dev` branch creates an automatic GitHub prerelease. The workflow computes the next minor prerelease version from `app_version.dart`, for example `1.1.0-dev.12` from `1.0.0`, updates the version shown in the app header, builds and tests it, packages it, attests it, and publishes it as a prerelease under the generated tag `v1.1.0-dev.12`. Prereleases are for testing and are not added to the interface registry.

The release contains:

- `trp-quick-edit-<version>.zip`, with one `trp-quick-edit-<version>/` folder holding the built interface;
- each screenshot on its own as `trp-quick-edit-<version>-<file name>`;
- `SHA256SUMS` with every file's checksum;
- `trp-quick-edit.json`, the ready-to-add entry for
  [`TrunkRecorder/interfaces`](https://github.com/TrunkRecorder/interfaces) with the release URLs,
  checksums, tag, commit and tier.

The files receive GitHub build provenance attestations. The release notes are the matching section of [`CHANGELOG.md`](CHANGELOG.md). To preview the package locally:

```sh
dart run tool/build_interface.dart
.github/package.sh v1.0.0
node .github/registry_entry.mjs v1.0.0
```

The archive keeps the empty `flutter_service_worker.js` and the custom bootstrap without service-worker registration, so an installed copy updates without a stale service worker.

After publishing, fork [`TrunkRecorder/interfaces`](https://github.com/TrunkRecorder/interfaces), add the release's attached `trp-quick-edit.json` as `interfaces/trp-quick-edit.json`, rebuild `index.json`, check the entry, and open the pull request. The registry's `add-release` can also write the same entry from the release:

```sh
./add-release https://github.com/kylegibbons/trp-interface-quick-edit v1.0.0 --tier community
./check interfaces/trp-quick-edit.json
```

`community` is the tier for repositories outside the TrunkRecorder organization; use `--tier official` only if the repository is moved there. Only stable tagged releases are listed in the registry; prerelease entries are attached for testing only.

## CI

`.github/workflows/ci.yml` runs Dart formatting, JavaScript syntax checks, `flutter analyze`, `flutter test`, the web build, the browser smoke test, and a release-package validation.
