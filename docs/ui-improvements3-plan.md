# UI improvements 3 plan

This plan covers the requests in [`ui-improvements3.md`](../ui-improvements3.md).
It builds on the existing Recent calls tab (`lib/features/live_recent/`) and
shared timeline (`lib/features/shared/call_timeline_view.dart`).

## Decisions

* Avoided talkgroups are no longer listed as chips. The top controls show a
  count button (`Avoided: N`) whenever N > 0. Pressing it opens a dialog that
  lists each avoided talkgroup with an **Allow** button per row (removes and
  persists immediately, no confirmation; allowing the last avoid closes the
  dialog) and a **Clear all** button (asks for confirmation in a nested dialog,
  then clears all persists and closes; Cancel keeps the avoid dialog open). The
  count badge pulses
  only when the avoid picker or a call avoid button actually adds a talkgroup
  (never on removals or no-ops), replacing the old chip highlight animation.
* The avoid talkgroup field is as wide as the longest label among **all**
  catalogue talkgroups (including row padding), with a minimum of 200 logical
  pixels and clamped to viewport width minus 24 px horizontal padding. It is
  calculated once when the catalogue first loads and never shrinks as options
  are filtered/avoided. The overlay panel uses the same width.
* Call talkgroup labels resolve in this order: the call's trimmed
  `talkgroup_tag`, the catalogue's talkgroup name for the call's system/id,
  then `Talkgroup <id>`. (This fixes conventional/analog calls whose records
  omit `talkgroup_tag` even though the catalogue knows the channel name.) The
  same helper is used by Recent calls, call details and All Units call rows.
  Avoid entries stay keyed and unlabelled in persistence; the avoid dialog and
  avoided count resolution read the talkgroup name from the live catalogue for
  that system/id and update when the catalogue entry changes. When the
  catalogue does not have the entry loaded, fall back to `Talkgroup <id>`
  (talkgroup) and `System <id>` (system). The avoid picker and the avoided
  count button/dialog are rendered disabled until the catalogue is loaded
  (tracked as a controller state set once the talkgroups catalogue message is
  received or an initial catalogue is provided, cleared on greeting reset).
* **Load N Calls** merges pending calls, scrolls the call list to the top, and
  marks exactly the calls loaded by that press as new. Only calls that actually
  render in the visible list after that press are highlighted. A highlighted
  call loses its new status as soon as it leaves the rendered list for any
  reason (clearing, avoid filtering, a reset, the 100-call cap overflowing it
  into the history queue, or the Hide named calls filter hiding it), as well as
  on the next **Load N Calls** press. Pending calls arriving while scrolled
  still leave the visible list anchored where it is until the button is
  pressed.
* On wide layouts (using the existing breakpoints), each call card has one
  title line combining talkgroup name and the compact subheading (short system
  name, call length label, start time); narrow layouts keep the existing
  title/subheading layout and only the other card changes apply. The talkgroup
  name is not repeated in the subheading on any layout.
* The call length is labelled (`Length 0:04`) from `CallEntry`'s call-length
  fields (ms preferred over seconds), formatted like existing `formatCallTime`
  (`m:ss` / `h:mm:ss`), or `Length —` when there is no usable duration. The
  start time is the local wall-clock time formatted with
  `MaterialLocalizations.formatTimeOfDay` (prefixed `Started`). The details
  dialog shows greater detail: local
  wall-clock full date/time, ids, system/talkgroup names, frequency,
  emergency/encrypted pills (shown only when true), recording availability
  (derived with best judgement), path and source units; absent ids/path still
  appear with a placeholder.
* Timeline axis ticks are placed at transmission starts (unique block start
  times) instead of five evenly spaced marks. When the pointer is within the
  timeline strip and within 8 logical pixels horizontally of a tick, hover
  shows a separate snap indicator (the seek indicator does not move until a
  click) and a tap snaps the seek target/indicator to that tick; equidistant
  ticks break ties toward the earlier transmission. Unit row labels include the
  call's numeric TGID in parentheses when known, for example
  `Medic 13 (102)`.
* **Clear calls** clears the visible and queued calls, the older paging cursor
  and the older error for the current greeting. Pending calls are **not**
  cleared: they stay pending, keep counting up as normal, remain invisible until
  the user presses **Load N Calls**, and are highlighted when loaded by the next
  press. Clear keeps the catalogue, dropped calls, unit histories and persisted
  avoids. Pressing Clear always shows a confirmation dialog first; while it is
  open any playing call is paused (Cancel resumes from the same position and
  leaves calls intact; Confirm clears and stops playback). The normal empty/"no
  calls" message shows on an empty list. A clear acts as
  a barrier for call-list writes: any in-flight response of any kind that would
  add or change calls (refresh/poll, older page, load-new, etc.) arriving after
  clear is dropped via a generation check, and only pressing **Load N Calls**
  adds pending calls to the display afterward.
* **Hide named calls** is a session-only toggle (not persisted, so it survives
  Clear calls and greeting resets). A call is hidden only when it has at least
  one source unit and every source unit resolves to an explicit own-row name
  (`ResolvedName.hasExplicit`) on a known system. Pattern/inherited/OTA-only
  names do not count. Hidden calls remain in the data so pending counts,
  loading, avoiding and clearing are unchanged; only the rendered list changes.
  The hidden-call count is shown only while the filter is active and counts
  hidden calls in the visible list only. The filter control is disabled until
  the catalogue is loaded; if it was already on, its session-only state stays on
  across a greeting reset while disabled and takes effect once the catalogue
  reloads.

## Phase 1: labels, call state and timeline math

### Shared talkgroup labels

In `lib/domain/talkgroups.dart` / `lib/app/app_controller.dart`:

* Add a call-aware label helper that takes a `CallEntry` and returns the
  tag → catalogue name → `Talkgroup <id>` fallback, plus a catalogue-key helper
  for avoids/dialogs that resolves talkgroup name → `Talkgroup <id>` and
  system name → `System <id>`, reacting to catalogue updates.
* Use the call-aware helper in `LiveRecentView`, the call details dialog and
  `AllUnitsView` call rows instead of duplicating tag/id fallback logic.
* Track a catalogue-loaded state in the controller (set on the talkgroups
  catalogue message or initial catalogue, cleared on greeting reset) and render
  `AvoidTalkgroupDropdown` (rendered disabled while loading, not hidden) and
  the avoided count button/dialog disabled until then. The per-card avoid
  button stays enabled before catalogue load (pulsing the count and removing
  matching calls as usual).
* Keep avoid keys (`systemId`, numeric talkgroup id) unchanged; analog calls
  with a catalogue name for their frequency-derived talkgroup id are avoidable
  the same way.
* Cover tag, catalogue-only, id-only and unknown-talkgroup cases in domain /
  controller tests, including the analog/conventional fixture case with no
  `talkgroup_tag`.

### Clear calls and transient hide filter

In `lib/domain/calls.dart` and `lib/app/app_controller.dart`:

* Add `CompletedCalls.clear()` / `CallsState.clearCalls()` that return an empty
  visible list with no queue, cursor or older error, keep `pending` intact, and
  reset the cap flag for the cleared list.
* Add `AppController.clearCalls()`: apply the clear, stop playback when its
  active path is no longer present, advance a call-list generation used to
  ignore **any** stale in-flight response that would write calls, queue, cursor
  or pending (including `loadOlderCalls`, refresh/poll and `loadNewCalls`), and
  notify. Disable/hide the button unless there is at least one call in the
  visible list (pending, queue, cursor or in-flight requests alone do not
  enable it; calls hidden only by the Hide named calls rendering filter still
  count).
* Add the session-only `hideNamedCalls` flag and toggle (control disabled until
  the catalogue is loaded; flag does not reset on greeting reset). Add a pure helper that
  decides whether a call is "all explicitly named" from the catalogue and the
  call's `srcList` (non-empty, every unit has a known system and explicit own
  row). Do not persist it in preferences.
* Keep behavior unchanged for pending calls, the 100-call cap, avoids and
  greeting reset aside from clearing highlighted paths at the view layer.

Add tests in `test/domain/calls_test.dart` and
`test/app/calls_controller_test.dart` for clear state (visible/queue/cursor
cleared, pending retained), any stale in-flight response dropped after clear
(older page, refresh/poll, load-new), pending still counting up and only
becoming visible on the next Load N Calls, active playback stopping on clear,
and named-call classification (explicit, inherited, mixed, unknown system,
empty sources).

### Timeline tick and snap helpers

In `lib/domain/timeline.dart`:

* Expose the unique transmission-start fractions/positions for a `CallTimeline`
  (sorted block starts, clamped, ignoring zero-length/duplicate starts).
* Add a helper that snaps a pointer fraction (or pixel offset) to the nearest
  transmission start within a threshold (ties prefer the earlier start),
  otherwise keeps the pointer fraction.
* Extend `test/domain/timeline_test.dart` for duplicate starts, first/last
  blocks, threshold boundaries and no-tick timelines.

## Phase 2: timeline interaction

In `lib/features/shared/call_timeline_view.dart`:

* Replace the five evenly spaced marks in `_buildAxis` with positioned tick
  lines at the transmission starts. Keep the axis height and seek behavior.
* Track hover/pointer position over the timeline strip with `MouseRegion` and
  `GestureDetector`; show a separate snap indicator/cursor on the nearest tick
  when within 8 logical pixels horizontally (seek indicator stays put until
  tap), and use the snapped time on tap. Clear the hover indicator when the
  pointer leaves; hover outside the strip does not snap.
* Show the call's numeric TGID in parentheses on each unit row label and its
  tooltip when `record.talkgroupId` exists; keep ellipsis behavior at phone
  width and leave the label unchanged when the TGID is unknown.
* Update timeline widget tests in `test/widgets/live_recent_test.dart` for tick
  placement, snapping within/outside the threshold, hover clearing and TGID
  labels.

## Phase 3: Recent calls controls and cards

In `lib/features/live_recent/live_recent_view.dart` and its helper widgets:

### Top controls

* Size `AvoidTalkgroupDropdown` from the longest label across all catalogue
  talkgroups (minimum 200 px, max viewport width - 24 px), computed once when
  the catalogue first loads and never shrinking with search/avoid filtering;
  use that same width for the options overlay. Update dropdown tests for
  narrow/wide widths and width stability.
* Replace `AvoidedTalkgroupChip` rendering with an `Avoided: N` count button
  (`Key('avoided-talkgroups-count')`), disabled until the catalogue is loaded.
  On press show a dialog (also disabled until catalogue load) listing avoided
  talkgroups (catalogue label or `Talkgroup <id>` + system short name or
  `System <id>`) with per-row **Allow** buttons (immediate removal/persist;
  allowing the last closes the dialog) and **Clear all** (nested confirmation;
  clears all persists, then closes; Cancel keeps the dialog open); removing
  updates the count and persists through existing controller methods.
  Replace/remove the chip widget and its tests.
* Animate the count button (scale/background highlight) only when an avoidance
  is actually added from the picker or from the card avoid button. Do not
  animate removals or no-op adds. Card avoid buttons remain enabled before the
  catalogue loads and still animate/remove matching calls.
* Put **Clear calls** in the Recent calls header/actions with a stable key
  (`call-clear-list`), enabled only when there is at least one call in the
  visible list, including calls currently hidden by the rendering filter
  (disabled/hidden otherwise). Pressing it always opens a confirmation dialog
  (with stable keys); while open any playing call is paused. Cancel resumes
  playback, Confirm calls `controller.clearCalls()` and shows the normal
  no-calls message. Keep **Load N Calls** across from the title.
* Add a **Hide named calls** filter control (`calls-hide-named`) with a visible
  hidden-call count when active. Apply the filter only when building the visible
  call list; show an empty/footer message when the filter hides every call.
  **Load N Calls** stays enabled whenever pending calls exist (even if they
  would be filtered too), independent of the filter; the Clear button rule
  above is unaffected by rendering-level hiding.

### Load new behavior and highlighting

* On **Load N Calls** press: capture the pending paths, call
  `controller.loadNewCalls()`, clear previous highlights, set as highlighted
  only the captured paths that are present in and render in the resulting
  visible list, and scroll the list to the top after the frame. Do not let the
  scroll-anchor restoration override this explicit top scroll; keep anchoring
  for pending changes while the button is not pressed.
* Highlight new cards with a distinct card tint/border and a **New** badge
  (`Key('call-new-$path')`). Prune highlights whenever a path leaves the
  rendered list (clearing, avoiding, reset, 100-call cap overflow into the
  history queue, or Hide named calls filtering) so a call that later returns is
  not marked new; replace highlights on the next button press.
* Update the existing scroll-preservation and top-loading tests and browser
  smoke scenarios for the new scroll-to-top and highlight lifecycle.

### Call card layout and metadata

* Resolve the talkgroup label with the shared call-aware helper.
* On wide layouts (existing breakpoints), render a single heading line:
  talkgroup title, then the compact subheading (short system name with
  full-name tooltip, `Length <m:ss>` / `Length —`, `Started <time>` from the
  call-entry duration fields), using ellipsis/flexible
  layout so long names keep play/avoid/info controls usable. On narrow layouts
  keep the existing title/subheading structure. Do not repeat the talkgroup
  name in the subheading on any layout; the length/start labels and info button
  still apply everywhere.
* Add the details info icon button (`call-info-$path`) opening a scrollable
  `AlertDialog` with: talkgroup name/id, system short/full name and id, start
  date/time (local wall-clock full date/time), length, call/transmission ids
  (shown, placeholder when absent), frequency when present, emergency and
  encrypted pills shown only when true, recording availability (derive state
  with best judgement), path (placeholder when absent), and source units with
  resolved names/ids. Add stable keys for the dialog title, fields and close
  action.
* Keep failed-recording, active playback time, play/pause, avoid, unit editing
  and existing timeline behavior working with the new layout.

Update `test/widgets/live_recent_test.dart` for the count button/dialog
(disabled before catalogue load, last Allow closes, Clear all confirmation,
Cancel keeps dialog), clear-all/allow persistence, animation, dropdown width
(min 200, viewport clamp, stable across filtering), load scroll/highlight
lifecycle, combined heading line on wide vs narrow, length/start labels, info
dialog contents, Clear calls confirmation pausing/resuming playback, Clear
enabled for filtered calls, all-hidden footer/Load behavior, and hide-named
filtering/counting.

## Phase 4: fixtures, browser smoke, docs and screenshots

* Extend the fixture recorder (`tool/test_recorder/fixture_client.js`) with an
  analog/conventional-style call whose `talkgroup_tag` is absent but whose
  talkgroup catalogue name is present, plus enough calls/units to exercise
  hide-named, clear, highlighting and timeline snap checks.
* Update `tool/browser_smoke.mjs` for the new UI: avoid count dialog and
  removal, width/selection, load scroll-to-top + persistent highlight until the
  next load, clear list, hide-named toggle, analog talkgroup name, call
  details dialog, length/start labels, single-line heading, timeline ticks and
  snapping, and TGID labels.
* Record the concrete decisions (label precedence, avoid dialog/animation,
  load/highlight semantics, clear behavior, transient named-call filter,
  timeline snapping) in `docs/decisions.md`. Update `README.md` only where
  behavior/test coverage changed.
* Retake store screenshots after the UI changes: build the interface, run
  `node tool/capture_screenshots.mjs` (writes `web/screenshots`), then rebuild
  so `build/web` includes them.

## Validation

Run targeted tests while iterating, then after each phase and before finishing:

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
dart run tool/build_interface.dart
node tool/browser_smoke.mjs
```

Keep existing playback, All Units, editor, avoid and scroll-preservation tests
passing as regression coverage.
