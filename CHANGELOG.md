# Changelog

## [0.2.0]

- Recent calls cards show a single-line heading on wide layouts, local `Length` and `Started` labels, and a call details dialog with talkgroup/system names and ids, timing, frequency, emergency/encrypted flags, recording availability, path and source units. Talkgroup names resolve from tags, live catalogue names (including conventional/analog calls) or ids, and timeline unit rows include radio IDs.
- Timeline axes place ticks at transmission starts and snap taps within 8 pixels with a separate hover indicator; the avoid control is an `Avoided: N` count button with an Allow/Clear all dialog and add-only pulse, and the avoid field sizes to the longest catalogue label.
- `Load N Calls` scrolls to the top and marks only the calls it loads as new until they leave the rendered list or the next load; `Clear calls` confirms, pauses/resumes playback, keeps pending calls and drops stale in-flight responses; `Hide named calls` filters fully explicitly named calls for the session.
- Fixture recorder `extendedHistory` scenario and browser smoke cover analog talkgroup names, call details, timeline snapping, clear, hide-named and highlight lifecycle; store screenshots retaken.

## [1.0.0]

- Flutter web interface for browsing recent calls with per-unit timelines and playback, and editing unit names from the Recent calls or All Units tabs.
- Unit catalogue merging the radio registry, explicit and inherited unit names, OTA aliases, MDC1200 markers and concluded calls, with duplicate transmission counting prevented.
- Virtualised All Units table with system and name-status filters, search, sorting, decimal/HEX display, resizable columns, unit details and persisted preferences.
- Shared editor with explicit save, cancel and focus handling, one edit in flight, retries, timeout and disconnect handling, phone-width sheet, and listen-access notices.
- Completed-call pagination, pending-call loading, avoided talkgroups, shared audio playback, click-to-seek timelines and missing-recording handling.
- Release packaging with standalone screenshots, `SHA256SUMS` and build provenance attestations.
