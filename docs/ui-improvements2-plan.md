# UI improvements 2 plan

This plan covers the requests in [`ui-improvements2.md`](../ui-improvements2.md).
The "live calls page" is the existing **Recent calls** tab in
`lib/features/live_recent/live_recent_view.dart`; the old On the air section was
removed in the previous round.

## Decisions

* New `concluded` calls are held in a pending list and are not added to the
  visible list until the user presses the header **Load N Calls** button,
  placed across from the Recent calls header (the visible call-count label was
  removed). Greeting history is the initial baseline and still appears
  immediately.
* Pending calls are deduplicated by path, newest first, and cleared by a fresh
  greeting/reset. The pending count is the number that will be added when the
  button is pressed, after avoided talkgroups are filtered out.
* The visible list is capped at the newest 100 calls unless the user has
  requested more with **Load older** during the current connection/greeting.
  Once that flag is set, the cap is not re-applied. Calls displaced by the cap
  move into the older-call queue rather than being lost, so **Load older** can
  reveal them. The flag, pending calls and displaced queue reset on a fresh
  greeting.
* An avoided talkgroup is identified by the stable system id plus numeric
  talkgroup id, matching the existing unit identity rule. Avoided talkgroups are
  filtered from greeting history, pending calls, older pages and new
  `concluded` calls. Adding an avoid removes matching calls from the visible
  list, pending list and older queue. Removing an avoid does not resurrect
  already-removed calls.
* Calls without a resolvable system or talkgroup cannot be avoided from the
  call button. Known talkgroups for the top-of-tab picker come from the
  catalogue's talkgroup names and from loaded/queued calls, labelled with the
  resolved talkgroup and system short names.
* The call subtitle shows the short system name; its tooltip shows the full
  configured system name when available, otherwise the same fallback label.
* Timeline end time is the call/timeline duration. Current time is shown above
  the playback cursor whenever the call is active (playing or paused), not only
  while audio is advancing.
* Space pauses only a currently playing call; it does not resume a paused call.
  It is ignored while editable text has focus or when modifiers are held.
* Opening the shared edit sheet pauses playback only if audio was playing.
  Closing the sheet resumes only the call that this sheet paused, and only if it
  is still the active, available call. Cancel, successful save, and failure
  dismissal all finish the sheet; an error dialog inside the still-open sheet
  does not resume yet.

## Phase 1: call state, avoid state and persistence

### Talkgroup identity and avoidance

Add a small domain type (for example `lib/domain/talkgroups.dart`) for:

* stable `(systemId, talkgroupId)` keys and equality/hash/compare;
* resolving a key from a `CallEntry` through `SystemDirectory`, using
  `record.systemIdIn(systems)` and `record.talkgroupId`;
* display labels: resolved talkgroup name from the catalogue/call tag, falling
  back to `Talkgroup <id>`, with the system short name for disambiguation;
* normalizing/deduplicating avoid lists.

### Pending calls and the 100-call cap

In `lib/domain/calls.dart`:

* Add `pending` to `CompletedCalls` (and expose it through `CallsState`),
  sorted newest first and unique by path.
* Change `insertConcluded`/`applyConcluded` so a live call updates active calls
  and the catalogue but enters `pending` instead of `visible`.
* Add operations to:
  * merge pending calls into `visible` (`loadNewCalls`), clear pending and
    deduplicate by path;
  * move visible overflow above 100 into `historyQueue` unless
    `requestedMoreCalls` is true, keeping the queue sorted newest first so the
    existing page reveal order stays correct;
  * mark `requestedMoreCalls` when older calls are requested (both greeting
    queue reveal and `callsQuery` paging), disabling the trim for the rest of
    the greeting;
  * remove calls matching avoided talkgroup keys from `visible`, `pending`,
    `historyQueue` and any incoming merge;
  * clear pending/requested-cap state on greeting reset while leaving persisted
    avoidance under controller ownership.
* Keep existing path deduplication, newest-first ordering, `hasMore`/cursor
  behavior, and scroll-anchor inputs stable.

Add tests in `test/domain/calls_test.dart` for pending buffering/deduplication,
Load new merging, overflow trim and queue move, cap disabled after Load older,
avoid filtering across all lists, greeting reset, and edge cases around no
talkgroup/unknown system.

### Persisted avoid list

Add a versioned preference value and store alongside the existing All Units
store (for example `lib/storage/avoided_talkgroups.dart`, reusing
`PreferenceStorage`):

* one storage key such as `trp-quick-edit.avoided-talkgroups`;
* JSON with version, an array of `{systemId, talkgroupId}` entries, defensive
  decoding, duplicate removal, invalid-entry skipping, and defaults on
  malformed/wrong-version data;
* queued non-blocking writes matching `AllUnitsPreferencesStore`, so rapid
  avoid/unavoid changes stay ordered and storage failures do not break browsing.

Add storage tests for round-trip, malformed/missing fields, duplicates, wrong
version and queued writes.

### Controller wiring

In `lib/app/app_controller.dart`:

* Load the avoided-talkgroup store synchronously in the constructor before
  bridge events arrive, like All Units preferences.
* Expose the avoided keys and `avoidTalkgroup(key)` / `allowTalkgroup(key)`
  methods that update state, persist through the store and notify listeners.
* Apply the avoid predicate whenever calls enter from greeting `history`,
  `callsQuery` pages and `concluded` messages; removing an avoid persists and
  updates state but does not restore removed entries.
* Add `loadNewCalls()` and pass the pending count/button state to the view.
  Preserve `playback` as-is when avoid filtering removes a call.
* Keep catalogue updates for concluded calls, active-call replacement and
  unit refresh unchanged; only visibility is delayed.
* Reset pending calls and the requested-more flag on greeting/disconnect reset,
  never the persisted avoid list.

Add controller tests in `test/app/calls_controller_test.dart` and
`test/app/app_controller_test.dart` for persisted avoids applying to a reloaded
greeting, pending/load-new flow, cap behavior, avoid removal from all call
lists, catalogue/active-call updates still happening immediately, and reset
behavior.

## Phase 2: Recent calls UI

In `lib/features/live_recent/live_recent_view.dart`:

### Controls at the top

Add a controls/toolbar area at the top of the tab, above the call list:

* When pending calls exist, show a **Load N Calls** button
  (`Key('call-load-new')`) across from the Recent calls header, calling
  `controller.loadNewCalls()`. Hide it when pending is zero. Do not show a
  call-count label in the header.
* Show avoided talkgroups as removable chips (`Key` per system/talkgroup),
  visible whenever the avoid list is non-empty and even when the call list is
  empty. Removing a chip calls `allowTalkgroup`.
* Add a searchable **Avoid talkgroup** dropdown at the top populated from known
  talkgroups (catalogue names plus currently loaded/queued calls), excluding
  already-avoided entries. Selecting an entry calls `avoidTalkgroup`.
* Keep the controls above the scrollable list so the pending button and chips
  remain visible while scrolled; adjust the viewport/scroll-preservation helper
  if needed while retaining existing anchor behavior.

### Call card behavior

* Add an avoid-talkgroup button (`Key` per call) on each call card that avoids
  the call's resolved system/talkgroup. Hide or disable it when the call has no
  resolvable talkgroup/system.
* Subtitle shows the system short name instead of the full name. Put a tooltip
  around the system label with the full configured name (fallback when no full
  name exists), keeping the talkgroup and formatted duration in the same
  compact line and preserving ellipsis at phone width.
* Keep existing playback controls, failed-recording state, timeline tap/edit,
  and timestamp display; new labels are added below.

Update `test/widgets/live_recent_test.dart` for the pending button/count,
Load new merging, avoid button, top picker, chips/removal, short-name tooltip,
and removal of all occurrences. Update existing tests and
`tool/browser_smoke.mjs` expectations that assumed a new call was prepended
immediately: the new call must instead appear as pending until Load new calls is
pressed, and scroll-position preservation must still hold when it is loaded.

### Cap and scroll behavior

Exercise the 100-call cap at the widget/controller level:

* pending calls do not count against the visible cap until loaded;
* loading new calls keeps only 100 visible newest calls before Load older;
* after Load older, further new calls can grow the list past 100;
* existing scroll anchoring still keeps the visible call in place when pending
  calls are merged while scrolled away from the top.

## Phase 3: timeline labels and playback interactions

### Timeline end and current time

In `lib/features/shared/call_timeline_view.dart`:

* Reserve a label band above the timeline track instead of drawing times over
  transmission lanes. Show the timeline end time (`formatCallTime` of call
  length) above the right end of the track always, and the current playback
  time above the scrubber when the call is active (playing or paused).
* Position the current-time label from the same clamped fraction as the cursor
  and constrain it inside the track bounds so long labels do not overflow.
  Avoid overlap between the end-time and current-time labels, including on
  narrow/phone widths; use a two-level strip or equivalent collision-safe
  layout.
* Add stable keys (for example `call-timeline-end-time-$path` and
  `call-timeline-current-time-$path`) and update the timeline/playback widget
  tests for inactive, playing, paused, ended/cleared and compact-width states.

### Space-to-pause

Add a top-level keyboard handler (in `lib/app/app_shell.dart` or a shared
playback keyboard wrapper) that:

* responds to a plain space key-down only when `controller.playback.isPlaying`;
* calls `controller.playback.pause()` and consumes the event so the page/list
  does not scroll and a focused control does not also activate;
* ignores key repeats, modifier combinations, and any focus inside an editable
  text field (search, editor field), including the open editor sheet/dialogs;
* does nothing when paused so space never resumes playback.

Cover this with widget tests for playing -> paused, paused -> unchanged, text
field focus ignored, and modifier/other-key cases.

### Pause and resume around the edit sheet

Factor the duplicated modal sheet code from
`lib/features/live_recent/live_recent_view.dart` and
`lib/features/all_units/all_units_view.dart` into a shared helper (for example
`lib/features/editor/unit_editor_sheet.dart`) that owns the sheet route and
playback pause/resume lifecycle.

In `lib/app/playback_controller.dart` (or the helper's controller-facing API):

* add an edit-pause guard that pauses only when audio is playing and records
  that this sheet caused the pause;
* resume only if the guard owns the pause, the call is still active and
  available, playback has not ended/stopped/failed/disconnected, and the sheet
  is actually closing (in a `finally` around the modal route);
* clear the guard on stop, end, error and disconnect so a later sheet close
  cannot start unexpected audio.

Use one shared helper for both the Recent calls and All Units phone/tablet edit
sheets so the behavior is identical. Keep the inline All Units editor and sheet
error dialog behavior unchanged (the sheet stays open on save error).

Add unit/widget tests for:

* playing call pauses on sheet open and resumes on cancel and successful save;
* paused call stays paused after sheet close;
* failure keeps audio paused while the sheet remains open, then resumes on
  dismissal/cancel if it was playing before;
* no resume after the call ends, fails, stops, or disconnects while the sheet
  is open;
* the All Units sheet follows the same behavior.

## Phase 4: fixture, browser and documentation updates

Extend `tool/test_recorder/fixture_client.js` as needed:

* make `pushConcludedCall` accept talkgroup/system overrides (and optionally
  emit several pending calls) so tests can exercise pending counts, cap
  overflow and avoiding a new call's talkgroup;
* add or reuse fixture entries with distinct talkgroup tags/IDs and the full
  config system name already present in `greeting-config.json`.

Update `tool/browser_smoke.mjs` to validate the built UI in Chromium for:

* new concluded calls stay hidden and increment the pending button count until
  Load new calls is clicked;
* the existing scroll-preservation scenario now uses the pending/load flow;
* avoid via call button and via the top picker removes calls, adds chips, and
  survives a reload through persisted preferences;
* short system name is rendered while the full name appears in its tooltip;
* timeline end/current labels appear for active playback/pause;
* space pauses playing audio and does not resume when pressed again;
* opening/closing an edit sheet pauses/resumes audio as expected (and stays
  paused for a previously paused call).

Update `README.md` only where behavior, test coverage or storage keys change,
and record the concrete decisions (avoid identity, persisted key, pending/cap
semantics, timeline label behavior, edit-pause guard) in `docs/decisions.md`.

## Validation

Run after each phase and before considering the work complete:

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
dart run tool/build_interface.dart
node tool/browser_smoke.mjs
```

Run targeted widget/controller tests first while iterating; keep existing
playback, All Units, editor and scroll-preservation tests passing as regression
coverage.
