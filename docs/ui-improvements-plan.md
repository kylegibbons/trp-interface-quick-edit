# UI improvements plan

This plan covers the requests in [`ui-improvements.md`](../ui-improvements.md). Decisions confirmed during review:

* Unit names stay in the left gutter and also appear on each transmission block.
* Only one unit row expands at a time.
* The Live / Recent tab is renamed to Recent calls.
* Call timelines in expanded unit rows support play, pause, and seek.

## Phase 1: theme and version foundation

### Color theme

Implemented in `lib/app/app_theme.dart` from the palette at `https://coolors.co/354f52-f4442e-bdbbb0-6f9ceb-918ef4` and wired into `lib/app/app_shell.dart`.

* Deep slate-teal `#354F52` is the primary color, app bar background, and heading color.
* Blue `#6F9CEB` is the secondary color for focus rings, tab indicators, and progress.
* Violet `#918EF4` is the tertiary accent color.
* Signal red `#F4442E` is used for errors, emergencies, and recording status.
* Warm gray `#BDBBB0` is the base for neutral surfaces, borders, and muted fills.

### App version

Add one source of truth for the TRP Quick Edit version, for example `lib/app/app_version.dart`. Use it from both the header and `tool/build_interface.dart` so the UI version matches `interface.json`.

## Phase 2: header

In `lib/app/app_shell.dart`:

* Replace the two-row app bar and status area with a single-line header.
* Show the app name, the TRP Quick Edit version, and a connection status icon.
* Give the status icon distinct connected, connecting, and disconnected states.
* Show the recorder version in the status icon tooltip, using `hello.version` with an unknown fallback.
* Remove access and user from the header.
* Keep connection notices and last-error visibility so failures are not hidden.
* Update `test/app/app_shell_test.dart` and the browser smoke test.

## Phase 3: timeline and Recent calls

### Timeline scale

In `lib/domain/timeline.dart`:

* Use a timeline span of `max(callLength, 60 seconds)`.
* Position transmission blocks and the playback cursor against that span.
* Convert seek clicks using the span, then clamp the result to the real call length.
* Keep long calls proportional to the full width with no horizontal scroll.

Add tests for calls shorter than 60 seconds, calls around 60 seconds, longer calls, zero-length calls, and clicks near or after the call end.

### Timeline presentation

* Keep the unit label in the left gutter and render the unit name on each transmission block.
* Increase contrast between unit lanes and between the lanes and the top axis.
* Use theme colors for the axis, lane backgrounds, blocks, emergency blocks, and playback cursor.
* Keep click-to-seek, playback cursor movement, phone-width behavior, and row click to edit.
* Factor the timeline into a shared playable and seekable widget that the Recent calls list and expanded unit details can both use.

### Recent calls list

In `lib/features/live_recent/live_recent_view.dart`:

* Remove the On the air section and active-call cards.
* Stop rendering dropped calls. Keep internal handling needed to remove matching active entries, or remove it if it becomes unused.
* Rename the tab to Recent calls.
* Preserve scroll position when calls are prepended:
  * keep a stable key for each call;
  * track an anchor call and offset when the user has scrolled away from the top;
  * after new calls are inserted, correct the scroll offset so the same content stays in view;
  * allow new calls to appear normally when the list is at the top.

Add widget tests for prepended calls while scrolled and at the top. Update `test/widgets/live_recent_test.dart` and smoke scenarios for the removed sections and renamed tab.

## Phase 4: All Units data

Extend `UnitQueryRow` in `lib/domain/unit_query.dart` with the pattern name from `ResolvedName.patternName` and the last talkgroup ID and name.

Extend `UnitCatalogue` and the controller to:

* parse talkgroup names from the greeting `talkgroups` message;
* record each unit's last talkgroup and timestamp from calls, using `talkgroupId` and `talkgroupTag`;
* parse top-level `recent`, `tgs`, and affiliations from `radioQuery {what: "unit"}` answers;
* merge registry and call data without lowering newer observations.

Add a per-unit call history state to `AppController`:

* load the first page with `callsQuery(system, unit, limit: 5)`;
* store entries, cursor, loading state, error, and whether more pages exist;
* deduplicate entries by path;
* expose methods to load unit details and load more calls;
* clear or invalidate cached history on greeting reset and disconnect.

Add domain and controller tests for talkgroup name resolution, last talkgroup updates, registry detail parsing, pagination, duplicate entries, and reconnect reset.

## Phase 5: All Units table

### Names and columns

* Show the Name cell only when the unit has an explicit name.
* Add a Pattern name column showing the resolved pattern name.
* Add a Last talkgroup column showing the resolved talkgroup name.
* Keep editing behavior unchanged: editing starts from the explicit name, and saving empty clears it.
* Update search, sort, and existing row tests for the new display rules.

### Resizable and rearrangeable columns

Define stable column identifiers, default order, default widths, and minimum and maximum widths.

Add column order and widths to `AllUnitsPreferences` in `lib/storage/preferences.dart`:

* decode stored values defensively;
* keep every known column once and ignore unknown column identifiers;
* clamp invalid widths;
* preserve compatibility with previously stored preferences.

In `lib/features/all_units/all_units_view.dart`:

* keep clicking a sortable header to change sort;
* add drag handles so headers can be reordered;
* add divider drag targets so columns can be resized;
* persist changes through controller preference updates;
* render headers and rows from the stored order and widths;
* size the horizontal table from the sum of column widths.

Add tests for resizing, reordering, persistence across reload, invalid stored settings, and table behavior at phone width.

### Expanded unit details

Clicking a unit row expands a detail panel beneath it. Only one row is expanded at a time, and clicking the row again collapses it. Clicking the name editor or header controls does not toggle expansion.

The panel shows:

* talkgroups seen on, with names and counts;
* the last talkgroup name;
* the last five calls for the unit, each with a compact playable and seekable timeline;
* loading, empty, and error states;
* a Load more button that requests the next page with the stored cursor.

Use the shared timeline and playback controller so the expanded call timelines support play, pause, and seek. Handle stale responses when a row collapses, another row opens, or the connection resets.

Add widget tests for expansion, single-open behavior, detail data, pagination, errors, and playback from an expanded row.

## Phase 6: validation and fixture updates

Extend `tool/test_recorder/fixture_client.js` and fixtures for:

* `radioQuery {what: "unit"}` detail fields such as `recent` and `tgs`;
* `talkgroups` greeting data;
* `callsQuery` filtering by system and unit with cursor pagination.

Update `tool/browser_smoke.mjs` for the renamed tab, removed active and dropped sections, header icon and tooltip, timeline block labels, scroll preservation, column resize and reorder persistence, and expanded unit details.

Run the full checks after each phase:

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
dart run tool/build_interface.dart
node tool/browser_smoke.mjs
```

Update `README.md` only where behavior or test coverage changes.
