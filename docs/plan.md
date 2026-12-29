# TRP Quick Edit — implementation plan

## Form and constraints

TRP Quick Edit will be a **Flutter Web** application. That is the only Flutter target that can be installed as a TRP interface: the recorder serves a folder of static files, with no server process of its own.

- The built app runs on its own recorder port and talks to the API on that same origin.
- It requests `"access": "control"` because saving a unit name uses `setUnitName`.
- It contains no analytics, accounts, CDN assets, external fonts or runtime requests beyond the recorder.
- Proposed interface ID: `trp-quick-edit`; display name: **TRP Quick Edit**.

The Flutter app will use the recorder's `/api/client.js` through a small JavaScript bridge rather than implement the WebSocket protocol independently. The bridge handles the connection, reconnection, state, queries, name edits and recorded-call URLs. Audio playback also stays in the browser's `HTMLAudioElement`, wrapped by the bridge. Timelines, filtering, tables and editing remain Dart/Flutter code.

## Data and identity

A unit is identified by **system_id + numeric unit ID**. The same ID on two systems is two different units. Short names from messages and commands are mapped to the system's stable `system_id`.

The app will combine:

- **TRP's radio registry** for units it has seen, including last heard, transmission count and talkgroup activity. At startup it asks for the registry's full retained window and capacity, per system, and indicates if a limit truncates the result. There is no periodic polling: recorder events carrying new information update the catalogue, and a new unit or the start of an edit triggers a single-unit `radioQuery` for that unit only.
- **Unit name messages** for explicit names, inherited name patterns and aliases heard over the air.
- **Recent calls and live calls** so newly observed units appear and trigger their single-unit lookup.

These sources are merged into one unit catalogue used by both tabs. A `concluded` call updates each participating unit's last heard time and increments its transmission count locally, counting duplicate copies that share a `transmission_id` once. A call therefore shows the unit's *current* name after an edit, rather than the historical name stored in the call record.

Name state must distinguish:

- an explicit name saved for that unit;
- a name inherited from a pattern match;
- an over-the-air alias;
- no name at all.

The current name is the explicit name, else the pattern name, else the OTA alias, else no name; this precedence holds regardless of the recorder's `unitNames.mode`. The bridge keeps the raw name rows and aliases and resolves this precedence itself rather than relying on `client.js`'s mode-dependent `unitName()`. The OTA alias is always shown to the user as a hint alongside the current name, and becomes the current name only when there is no explicit or pattern name. When there is no current name, the name cell and timeline row label show the unit ID. Editing starts with the explicit name, or blank when only an inherited name exists. Saving blank removes the explicit name and allows a pattern or alias to show through. The editor shows what will be inherited so clearing a name is not mistaken for a no-op.

## Tabs

### Live / Recent

The top section lists calls currently on the air that are being recorded, with system, talkgroup, elapsed time and participating units. Monitoring-only calls (`state: "monitoring"`) are not shown. Completed calls appear below, newest first, updating as `concluded` messages arrive. The list starts with the newest 100 calls and has a **Load older** button at the bottom that appends older calls using any remaining `history` entries and then the `callsQuery` cursor.

Each completed call has:

- play/pause;
- a top row with the time axis, used to seek by click; seeking starts playback immediately;
- a row for each unit beneath it, with transmission blocks positioned from that unit's start in the call audio to the next unit's start, or the end of the call;
- a moving playback cursor;
- click a unit's row to edit that unit's name.

Only one call plays at a time. When audio is missing, the timeline still renders with playback and seek disabled, and the call indicates that recording failed rather than appearing as a broken player.

Per-unit transmission timing is expected in completed `CallRecord.srcList`, but the supplied API docs do not document those fields, so this is open until tested against `protocol.ts` and a live recorder. Active calls have no per-unit timing and no seekable audio. Active calls therefore show status and participants only. Their full timeline and playback appear when the call is saved. Live streaming audio is outside this first version.

### All Units

A virtualised table shows unit ID, current name, name source (explicit, pattern, OTA or none), system, OTA alias, last heard and transmissions. A virtualised row list is needed because the registry can contain thousands of rows; Flutter's ordinary `DataTable` is unsuitable.

Controls provide:

- system: all systems or one system;
- name status: all, named (has an explicit name) or unnamed (no explicit name, even if an inherited or OTA name is shown);
- text search across current name, explicit name, alias and unit ID: trimmed, case-insensitive substring matching, including partial unit IDs;
- sort by ID, name or last heard, defaulting to unit ID ascending; clicking a column header changes the sort and toggles direction;
- a decimal/HEX toggle.

The All Units filters (system, name status and search), selected sort and direction, and decimal/HEX toggle persist in browser storage. Unit IDs display in decimal, or as `0x`-prefixed uppercase HEX with no fixed width, following the decimal/HEX toggle. MDC1200 units always display as prefixed HEX, even when the toggle is decimal. Search always matches both representations regardless of the display setting: `291` and `123` both find the unit shown as `0x123` in HEX, and `0x123` is an explicit HEX search. Because a numeric search can match both meanings, the result set may include both units.

Name cells use the same editor as the timeline. At phone width the table remains a table with horizontal scrolling; editing opens a full-width sheet so the input and its actions remain usable. Completed-call timelines shrink to fit the available width.

## Editing behaviour

One reusable editor will implement an explicit state machine: viewing → editing → saving. This prevents blur and button clicks from saving twice or saving when the user meant to cancel.

- **Check button or focus loss:** trim and save only if the value changed; an unchanged value is a no-op.
- **Escape or X:** restore the previous explicit name and send nothing.
- **Empty value:** valid, and removes the explicit override.
- **Saving:** one save is in flight at a time. The editor stays open with a progress indicator and the unit's row shows a pending indicator; other edits are blocked until the save resolves on the matching `unitNameEdited`, an `error` (shown in a dialog), or a 5-second timeout. On success the editor closes and the row confirms the new name; on failure the typed draft stays available for retry or cancel.
- **Failure:** keep the typed draft, show the error and allow retry or cancel. A failed save never appears as saved.
- **Disconnection:** a persistent connection/reconnecting indicator is shown while disconnected and editing is disabled. A connection drop during a pending save fails it immediately with the error dialog while keeping the draft; drafts are not automatically resent after reconnecting.
- **Concurrent changes:** an incoming change updates other rows immediately. An open draft is not overwritten, and the confirmed recorder value wins once a save completes.

Clicking X must not trigger a blur-save first. Pointer interaction with the editor's actions will claim the interaction before focus loss is handled, with tests covering X, Escape, check, Tab and clicking elsewhere.

If the connection has less than control access, everything remains browsable and playable, but editing is disabled. The explanation states the current access and signed-in user or anonymous state (from `hello` and `/api/session`), explains that editing needs control access both from the interface and the user, links to `/signin` when signing in is available, and notes when the interface itself must be changed to control access by its owner.

## Structure and delivery

A small `api` layer owns the bridge, immutable snapshots and commands. A shared unit catalogue feeds both tabs. Timeline layout, filtering, formatting and editing are separate from browser integration so they can be unit-tested in Dart.

The build will bundle Flutter's renderer and fonts locally, disable the service worker so interface updates are not cached, and produce a self-contained static folder containing `index.html`, assets and a generated `interface.json`. No files will occupy the recorder's reserved `api/` or `calls/` paths.

Validation will cover:

- timeline intervals, seeking, unit identity and live-to-recent transitions;
- decimal/HEX formatting and search, filters, sorting and persistence;
- registry/call/name merging, local transmission counting with duplicate `transmission_id` handling and system filtering;
- every edit commit and cancel path, including focus edge cases, pending-save blocking, timeout/error dialogs and disconnect during save;
- completed-call pagination with Load older and phone-width timeline/table layout;
- browser tests for saving, playback, access-disabled state and phone-width layout;
- a network check showing only same-origin requests;
- a manual pass through a recorder-served build.

For listing, a release workflow based on `trunk-interface-template` will build and attest the archive, screenshots and checksums. The registry pull request will run `add-release` and `check`. The listing will initially be community tier unless the repository is maintained under the TrunkRecorder organization, which is what makes an entry official.

## Open questions

- Verify the `CallRecord.srcList` fields that give per-unit transmission timing, and the fields that mark an MDC1200 unit, against `protocol.ts` and a live recorder. If there are start positions only, blocks stretch from a unit's start to the next unit's start or the end of the call. If there is no usable timing, the completed-call timeline needs revisiting.
- Verify the exact `radioQuery` row fields for last heard, transmissions and talkgroup activity, and how the registry's capacity and retained window are reported per system.
