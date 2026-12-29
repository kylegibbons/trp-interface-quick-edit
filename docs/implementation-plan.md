# TRP Quick Edit implementation plan

This plan turns the product decisions in [`plan.md`](plan.md) into build order, module boundaries and tests. API behaviour comes from [`api-docs.md`](api-docs.md); the recorder's `protocol.ts` and a live recorder settle the fields listed under "Spikes".

The repository currently contains documentation only. The build starts with a short spike, then proceeds in milestones that each leave a usable build. Product details already settled in `plan.md` are not repeated here.

## Milestone 0: resolve protocol unknowns

Run these against `/api/protocol.ts` and a live recorder before writing code that depends on their answers. Keep sanitized responses as test fixtures without tokens, user names or recorder paths.

Call timing. Capture completed calls with several units, repeated talkers and duplicate copies sharing `transmission_id`. Record the `srcList` fields that give a transmission's start and end, their units and how MDC1200 units are marked. Also check whether `entry.audio` is false when files were removed and what the audio URL returns then. The timeline depends on this answer. If only start times exist, blocks run to the next transmission or the call end. If no usable timing exists, stop before the timeline UI and agree on a fallback with the product owner.

Radio registry. Capture `radioQuery` answers for `summary`, `units` and `unit`. Confirm the system selector, the shape and units of the retained-window and capacity fields, truncation when `limit` is reached, and the row fields for last heard, transmission count and talkgroup activity. Confirm whether `hours` accepts the summary's retained window.

Unit names. Compare the recorder's handling of a unit's own row, ranges, digit patterns and regular expressions with the resolution rules in `client.js`. `mdcUnits` and `srcList` must identify the same MDC1200 units. The app needs the first matching inherited row and its substituted name, regardless of `unitNames.mode`.

Access and session. Confirm how `hello` and `/api/session` distinguish an interface configured for `listen` from a signed-in user without control access, and how a page detects that signing in is available. Also check what happens to a pending `setUnitName` when the connection closes.

Build toolchain. Pick a Flutter version and confirm its flags or configuration for local CanvasKit, bundled fonts and no service worker. Inspect the generated bootstrapper rather than relying on an older flag name.

Record the answers and any changed decisions in `docs/decisions.md`.

## Architecture

The app has four layers. Browser APIs stay at the edge so the rest can run in ordinary Dart tests.

`web/bridge.js` imports `TrunkClient` from `/api/client.js`, owns the connection and exposes a small command interface to Dart. It forwards recorder messages in arrival order, connection changes, query results and audio-element events. It sends `setUnitName`, `callsQuery` and session requests. It formats recorded-call URLs with `callUrl`. Nothing in the bridge resolves names, merges units, lays out timelines or filters rows. In particular it never calls the mode-dependent `client.unitName()`.

`lib/api/` wraps the bridge with Dart objects and generated or hand-written JS interop. It converts values at the boundary, assigns local ids to queries, and turns callbacks into a stream of typed events. Commands return futures where the recorder answers one client; commands such as `setUnitName` are fire-and-observe-message and are handled by the edit coordinator. The bridge is behind an interface so widget tests can use a fake recorder.

`lib/domain/` holds immutable models and pure operations. It owns unit keys, name resolution, catalogue merging, transmission counting, call ordering and pagination, decimal and HEX formatting and search, filter and sort functions, timeline layout, and the editor state machine. No layer here imports Flutter widgets, browser APIs or the bridge.

`lib/features/` holds controllers and screens. Controllers turn bridge events into snapshots and send user commands. Screens render snapshots, the virtualised units table, call lists, timelines, the shared editor and connection/access notices. A single app controller holds navigation, selected call and edit lock.

Proposed layout:

```text
web/
  index.html
  bridge.js
  interface.json
lib/
  main.dart
  app/
    app_controller.dart
    app_shell.dart
  api/
    recorder_bridge.dart
    bridge_events.dart
    models.dart
  domain/
    unit_key.dart
    unit_catalogue.dart
    name_resolver.dart
    calls.dart
    timeline.dart
    unit_format.dart
    unit_query.dart
    edit_state.dart
  features/
    live_recent/
    all_units/
    editor/
    connection/
    shared/
  storage/
    preferences.dart
test/
  domain/
  widgets/
  fixtures/
tool/
  build_interface.dart
  test_recorder/
```

## State and data rules

System identity is `system_id`. Short names from configuration, `status`, `unitNames`, `mdcUnits` and aliases are resolved through the current config and system metadata to that id. Calls normally carry `system_id` directly. Messages can arrive before the system map is complete during a greeting, so the event layer buffers rows carrying only a short name until the map or `hello` resolves them. System filters and stored preferences use the id, not the short name.

The unit catalogue is built from initial registry rows, subsequent single-unit rows, raw unit-name rows, aliases, MDC markers and calls. A concluded call updates last heard and transmission count for each participating unit. The count is monotonic: a registry row raises it when larger, and each unique `(system_id, transmission_id)` raises it once per participating unit. This prevents duplicates and late registry rows from undoing local observations. Keep the current session's observed transmission ids for deduplication; reset them when a fresh greeting replaces the session state.

Names keep their raw source. Current name is explicit, then the first matching inherited row, then the OTA alias, then empty, independent of the recorder's display mode. The OTA alias remains visible as a hint. The resolver returns the source and the inherited value separately from the edited value, because a blank explicit name still has a displayed current name and the editor must preview what removing the override would reveal.

Startup waits for `hello`, then asks each system for registry summary and its full retained rows, using the returned capacity and window. A full-page response is shown as possibly truncated. No periodic registry polling is added. New units seen in calls and the start of an edit trigger one `unitQuery` for that system and unit. Each request records the catalogue revision it started from, so a slow reply cannot overwrite a newer edit or concluded call.

Completed calls have one identity by `path`. Active calls come from `status.calls` with `state: "recording"`; monitoring calls are dropped. A concluded call is inserted once even if the same call was active, using the active call's id or transmission id where available. Live list order is newest first by start time and then path. Reconnect greeting data replaces the call snapshot and resets pagination; open editor drafts and preferences are kept.

Pagination starts with the newest 100 of the greeting's `history`. "Load older" appends the next 100 remaining history entries. When those run out, it sends the history cursor to `callsQuery` with limit 100. Results are deduplicated by path and merged in sort order. A request in flight disables the button. A `callsResult` error leaves the list intact and explains that older calls are unavailable, without advancing the cursor.

Playback lives in the bridge's single `HTMLAudioElement`. Starting another call stops the first. The Dart playback controller stores which call is playing, position and duration, and asks the bridge to play, pause or seek. A seek sets the position and starts playback. Missing audio comes from `entry.audio` or an element load error; the timeline stays visible with controls disabled and a recording-failed label. Active calls show only status and participants.

## Milestones

### Milestone 1: scaffold, build and bridge

Create the Flutter web project and the package layout. Add a build script that runs Flutter, copies `bridge.js` and writes `interface.json` with id `trp-quick-edit`, display name "TRP Quick Edit", API version 1 and control access. Configure local renderer and font assets, disable the service worker, and verify that no file is placed under `api/` or `calls/`.

Implement the JS bridge and its Dart wrapper with connection state, ordered messages, queries and the audio element. A page served with a fixture `TrunkClient` connects, receives a greeting, exposes `hello` access and user, runs `callsQuery`, sends `setUnitName`, resolves audio URLs and reports disconnect and reconnect.

Add static checks, Dart tests, the web build and a browser smoke test to CI. The smoke test records every browser request and fails on cross-origin requests.

Exit: a built interface loads from a plain static server, connects to the test recorder, handles a greeting and reconnect, and makes no external requests.

### Milestone 2: catalogue and pure domain

Implement unit and system keys, raw name rows, aliases, MDC markers, registry rows and call models. Write the name resolver for own rows, ranges, digit patterns and regular expressions, with source precedence and inherited-preview results. Build the catalogue merge, initial registry load, single-unit refresh and concluded-call counting.

Implement call identity, sorting, pagination merge and active-to-concluded replacement. Add timeline layout as a pure function of call length and the timing fields confirmed in Milestone 0, including repeated talkers and zero length calls.

Add unit tests for precedence, pattern matching and substitution, duplicate transmission copies, late query replies, system id mapping, missing or truncated registry data, call deduplication and timeline edges.

Exit: domain tests cover every rule in `plan.md` that does not need a widget or browser.

### Milestone 3: formatting, query and preferences

Implement decimal and `0x`-prefixed uppercase HEX formatting with no fixed width, and the MDC override. Keep display formatting separate from search. Search indexes the decimal string, the HEX string with `0x`, current name, explicit name and alias. A plain numeric query matches both ID representations; a query starting with `0x` matches only HEX. Names and IDs use trimmed, case-insensitive substring matching.

Implement system and name-status filters, search, stable sorting by ID, name or last heard, and ascending/descending toggling. Define tie-breakers so equal names and missing last-heard times have a fixed order.

Store the system id, name status, search text, sort column, direction and decimal/HEX choice in one versioned browser-storage value. Parse defensively, discard invalid values, ignore a missing system id and fall back to defaults. Write after changes without blocking the UI.

Exit: tests cover ambiguous numeric searches, MDC display and search, partial IDs, missing names and times, invalid stored preferences and system renames.

### Milestone 4: All Units table

Build the tab around a row-backed virtual list. Headers stay visible, rows build lazily, and horizontal scrolling keeps the table structure at phone width. Add the filter, search, sort and base controls. A missing name shows the unit id and name source says explicit, pattern, OTA or none. Incoming edits update rows immediately.

Build the reusable editor shell and state machine before wiring row editing. The machine has viewing, editing, saving and failed states. It holds the original explicit name, draft, inherited preview and submitted value. Add a global edit lock so only one save is in flight and other editors cannot open. A pending row shows progress. Success closes on the matching `unitNameEdited`; a protocol error fails the active save; five seconds without either times out. Failure keeps the draft open for retry or cancel. A late success message updates the confirmed catalogue but does not dismiss a failed editor.

Handle focus explicitly with an editor focus scope. Pointer down on cancel claims the interaction before focus loss can commit. Cancel and Escape restore the confirmed value and send nothing. The check action saves. Tab between controls inside the editor does not commit; moving focus outside the scope commits once. Clicking outside therefore commits once. Commit trims the draft and does nothing when the normalized value equals the explicit value. An empty value sends an empty name and removes the explicit row.

When disconnected, editing is disabled and a persistent connection notice is shown. A drop during a save fails that save at once, keeps the draft and never resends it automatically. Incoming changes update other rows and the confirmed side of an open editor without replacing its draft.

For listen access, keep browsing and playback available and show why editing is disabled: current access, signed-in user or anonymous state, whether signing in can help, the `/signin` link when available, and the need to change interface access when the interface itself is listen-only. Resolve the distinction using the Milestone 0 session fields.

At phone width, row editing opens a full-width sheet with the same state machine and actions.

Exit: widget tests cover the table, sorting, filters, sheet layout, every commit and cancel path, pointer and focus races, Tab, Escape, save blocking, timeout, protocol error, late success and disconnect during save.

### Milestone 5: Live / Recent calls and playback

Build the active-call section from recording calls only, with system, talkgroup, elapsed time and participants. Build the completed list from history and concluded events, with the first 100 entries and "Load older" through history and then the query cursor. Show dropped or error states without removing loaded calls.

Implement completed call rows with the shared timeline layout, click-to-seek time axis, moving cursor and unit rows. Clicking a unit opens the shared editor. Use one bridge audio element for all calls; stop the previous call before starting another. Missing audio disables playback and seeking while retaining timing blocks. Timelines fit the available width; all unit labels remain reachable on phone screens.

Connect concluded calls to the catalogue before the next frame so a call shows the unit's current name and updated count. When the same call leaves the active list, the completed entry takes its place.

Exit: widget tests cover active filtering, live-to-completed replacement, ordering, pagination, duplicate pages, seek math, repeated talker blocks, missing audio and phone width. Browser tests play a fixture recording, pause, seek and switch calls.

### Milestone 6: browser validation and recorder pass

Run the built app in Chromium against a small same-origin test recorder. Serve the built files, a fixture `TrunkClient` implementing the bridge contract, scripted messages and recordings. Cover saving with success, error, timeout and disconnect; read-only access and sign-in link; playback; Load older; reload with stored preferences; phone layout; and reconnect. Check the browser request log for same-origin-only traffic.

Run a manual pass with `trunk-pro --ui build/web` and with an installed `interface.json`, once with control access and once with listen access, signed in and signed out. Check name edits from another browser update this one, duplicate copies do not increase counts twice, old calls without audio remain readable, and a recorder restart recovers the connection.

Exit: all automated checks pass and the manual pass has no unresolved correctness issue. Record any limitation found only with the real recorder.

### Milestone 7: release and listing

Add the release workflow based on `trunk-interface-template`. Build the web folder, run tests, produce the archive, screenshots and checksums, and attest the archive. The registry pull request runs `add-release` and `check`. Use community tier unless the repository belongs to the TrunkRecorder organization.

Exit: the archive contains the same tested build, installs from the store, and updates without a stale service worker.

## Test boundaries

Unit tests own matching, precedence, merging, counting, searching, sorting, persistence parsing, pagination and timeline geometry. Widget tests use fake time, storage, bridge and audio to exercise state transitions and layouts without a browser. Browser tests use the real built app and real HTML audio against the fixture recorder. Bridge contract tests run in the browser because module loading and media events are browser behaviour. The live recorder pass checks assumptions the fixture cannot prove, mainly protocol details and audio failures.

Each milestone should keep `flutter analyze`, targeted tests and the production web build passing. Full browser and manual passes run at Milestone 6 and before release.
