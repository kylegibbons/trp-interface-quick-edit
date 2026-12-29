# Milestone 0 decisions: protocol and build toolchain

These answers were checked against trunk-pro **0.9.0**: its served `/api/protocol.ts`, its
`docs/api/client.js`, the upstream Rust source (`crates/trunk-pro`, `trunk-app`,
`trunk-core`, `trunk-recorder-plugin`), and an isolated live Linux recorder seeded with synthetic
calls and registry data. Sanitized response examples are in `test/fixtures/` (see its
[`README.md`](../test/fixtures/README.md)).

Where a finding changes an assumption in `plan.md` or `implementation-plan.md`, it is called out
under **Changed decision**.

## Call timing, identity and audio

### Transmission timing in `srcList`

`CallRecord.srcList` gives queue starts only:

| field | meaning |
|---|---|
| `src` | radio / unit ID (number) |
| `time` | Unix seconds when its transmission was heard |
| `pos` | seconds into the saved call audio; rounded to 0.01 s |
| `signal_system` | signalling that supplied the ID, e.g. `"MDC1200"`; `""` otherwise |
| `tag` | recorder-resolved display name, following `unitNames.mode` |
| `tag_ota` | raw over-the-air alias, or `""` |
| per-entry flags | `emergency`, `encrypted`, `duplex`, `mode`, `priority`; optional `lat`/`lon` |

There is **no per-entry end time**. `freqList[].pos`/`len` are call frequency stretches, not radio
blocks. A source entry is created when a radio starts talking; consecutive notes from the same
radio are merged into that entry's flags without changing its `time` or `pos`. When another radio
talks and the first returns (A, B, A), the recorder keeps three entries and the first radio appears
twice with the same `src` (fixture `greeting-history.json`).

Timeline layout rule: sort/use entries in their recorded order and draw each block from its `pos`
to the next entry's `pos`; the last block ends at the call audio length. Clamp both ends to
`[0, callLength]`; skip or zero-size blocks that fall outside. Unknown/empty `srcList` yields no
blocks while still showing the call. Zero-length calls still lay out safely.

Call audio length comes from `call_length_ms` (milliseconds, exact) when positive. `call_length`
is seconds rounded to the nearest whole second and is the fallback when `call_length_ms` is
absent or 0 (the recorder's `CallRecord.audio_ms` uses this same rule); `stop_time_ms -
start_time_ms` is normally the same span and is a last-resort fallback if both are missing. The
timeline UI does not need a product-owner fallback decision: start times plus next-start/call-end
are sufficient.

### Duplicate copies and identity

`path` is unique per stored copy. A call recorded from more than one site has one stored path per
kept copy, sharing `record.transmission_id` in the form
`<shortName>-<talkgroup>-<talker>-<startMs>`. `record.copies` lists each site's copy with its
`site_id`, `site`, `fate`, metrics and optional `preferred: true`; do not depend on array order to
find the preferred copy. Fixture `greeting-history.json` contains two copies of one transmission
with the same `transmission_id`.

- Call-list identity and deduplication use `path` (newest first by start, then path).
- Transmission counting is deduplicated by `(system_id, transmission_id)`: each unique id raises a
  participating unit's local count once. Keep the seen set for the current session and reset it on
  a fresh greeting.
- An active call moving to `concluded` replaces its active entry; use the active call id or
  transmission id where available so one transmission is not counted twice.

`CallRecord` JSON uses snake_case fields, with the Trunk Recorder spellings `freqList`, `errorList`
and `srcList`; flags may be `0`/`1` or booleans on input. The `.json` file on disk omits the
`audio`/`json` availability fields that `CallEntry` carries.

### Calls query

`callsQuery` accepts optional `system` (short name), `talkgroup`, `unit`, `from`/`to` (start time
in Unix ms), `path`, `cursor`, and `limit` (1–500, default 100). Results are newest first by
`start_time_ms` then `path`. `next` is an opaque cursor of the form `<start_ms>:<path>`; pass it
back as `cursor`. `audio`/`json` availability is per entry. Fixtures: `calls-result-page.json`
(one row plus `next`) and `calls-result-path.json`.

### Missing audio and `/calls/` behaviour

`CallEntry.audio` and `CallEntry.json` are optional booleans:

- absent => the file is kept (the browser build does not send these flags);
- `true` => kept;
- explicit `false` => gone, or soon to be gone.

The app treats explicit `audio: false` as unavailable immediately (disable playback and seeking,
keep the timeline and show a recording-failed label) and also handles an `HTMLAudioElement` load
error/HTTP 404 the same way. A JSON-only fixture call (`102-...`) has `audio: false` and its
audio URL answers HTTP 404.

`GET /calls/{path}` (and `.wav`/`.m4a` URLs from `callUrl`) requires non-null access; with signing
in on, an anonymous/unauthorized request is refused by the guard (401/404 as appropriate, not a
media stream). The handler confines paths to the capture directory/RAM spool (bad path components
=> 400), tries the exact path then swaps `.wav` and `.m4a` extensions, serves `200` with
`accept-ranges: bytes`, serves a single `Range` as `206` with `content-range`, answers an
unsatisfiable range with `416` and `content-range: bytes */<len>`, and answers missing files with
`404`. It may serve WAV bytes when `.m4a` was requested and the WAV fallback was found; the MIME
type follows the file actually served. Fixture `greeting-history.json` covers both `audio: true`
and `audio: false` entries.

### MDC1200 markers

An MDC1200-sourced ID appears in a call's `srcList` with `signal_system: "MDC1200"` (other
in-band signals can have other names such as `"FLEETSYNC"`). On connecting, the recorder sends
`mdcUnits { type, system, units }` for each system whose registry has any radio whose last ID
signal was MDC1200; the array is sorted ascending by numeric unit ID. It is generated from registry
rows, so it can include units outside the 24-hour `units` query window, and is omitted for systems
with no MDC units. Fixture `greeting-mdcUnits.json` (`[4003, 7187]`) shows this.

Both markers derive from the same unit ID/decoder signal. The catalogue merges them as a set (plus
MDC seen in calls), preserving the flag even if a later `units` query omits the row. IDs stay
decimal numbers in protocol/data; formatting applies the uppercase `0x`-prefixed HEX display for
MDC units. `tag`/`tag_ota` are not used to detect MDC.

## Radio registry

### Query shape and caps

`radioQuery` fields: `{ id?, what, system?, key?, hours?, limit? }` (sent with a command `id`; the
answer is `radioResult` with `what`, `system`, etc.). `what` is one of `summary`, `talkgroups`,
`units`, `tg`, `sites`, `unit`, `freqs`, `tones`, `lengths`. `summary` takes no system; every other
kind except unknown returns `{ what, error: "which system?" }` when `system` is missing and
`{ what, system, rows: [] }` for an unknown system. `unit` without `key` answers
`{ what: "unit", error: "which radio?" }`; an unknown key answers `row: null` (plus `unit`).
Unknown `what` answers `error: "unknown query <what>"`.

`summary` returns:

- `systems`: map keyed by **short name** (resolve to `system_id` through config), each with
  `since`, `talkgroups`, `tgs24h`, `units`, `units1h`, `units24h`, `newUnits24h`, `newTgs` (array
  of `{ tg, first, alphaTag }`), `unknownTgs24h`, `baseline`;
- `caps`: `{ talkgroups, radios, days }`, null meaning unlimited.

`caps` is global registry configuration, not per-system. Defaults from config:
`storage.registryDays` 365 and `storage.registryRadios` 20000. With `registryRadios > 0`,
`radios = registryRadios`, `talkgroups = max(registryRadios / 4, 5000)`; with `registryRadios = 0`
all three unit/talkgroup/pair caps are unlimited (`null` in JSON); `days` is `registryDays` when
nonzero, else `null`. `summary` ignores `hours` and `system` (fixtures `radio-summary.json`,
`radio-summary-hours-ignored.json`).

`since` is when the registry was created (Unix s), **not** the oldest row. `baseline` is true once
`now - since >= 3600`. `newUnits24h` and `newTgs` count rows with `first > now - 86400` and
`first - since >= 3600` (so nothing within the registry's first hour is "new").
`unknownTgs24h` counts talkgroups heard in 24 h with no name from the talkgroup file/air.

### Units query and rows

For non-summary queries, `hours` defaults to 24 and is clamped to `1..168` (inclusive), echoed in
the response (fixtures `radio-units-1h.json`, `radio-units-hours-clamp-hi.json`,
`radio-units-hours-clamp-lo.json`). `units` keeps rows with `last >= now - hours*3600`, sorts by
`lastTx` descending then `last` descending, and returns:

- `hours`, `total` (number of rows matching the time filter **before** `limit`), `rows`;
- `limit` defaults to 500 and is capped by `caps.radios`; a larger request returns at most the cap
  (no separate 500 maximum as in `callsQuery`). If `caps.radios` is `null` (unlimited), pass an
  explicit finite limit (e.g. `summary.units`) rather than relying on default truncation.
- `rows.length < total` means the limit truncated the response. A full page alone does not prove
  all retained rows were fetched; compare with `summary.units` as below.
- `partners` on each row is populated only for the first 100 rows (up to 3 each) to bound work;
  later rows have `partners: []`.

`UnitRow` fields:

- `unit`: numeric unit ID.
- `alias`: recorder display name resolved through the configured `unitNames.mode` plus OTA alias
  (see Unit names). It is **not** a reliable raw OTA alias or raw explicit name; do not use it as
  the catalogue's source name.
- `first`, `last`: Unix seconds first/last heard.
- `lastTx`: Unix seconds of last transmission, or `null` when none (`last_tx <= 0`).
- `tx`: transmission count; `txSecs`: transmitted seconds rounded to 0.1 s.
- `aff`: affiliated talkgroup or `null`; `affT`: Unix seconds of affiliation or `null` when no
  affiliation.
- `reg`: boolean registration seen, or `null` unknown.
- `tgs`: `[[talkgroup, count], ...]`; `partners`: `[[unit, callsTogether], ...]`.
- `new`: as defined above.

Fixture `radio-units-default.json` shows these fields, including null `lastTx`/`affT`/`reg`;
`radio-units-limit1.json` shows `total` > `rows.length`.

### Unit detail and other queries

`unit` ignores `hours` (no time filter), returns the retained row if present:
`{ what:"unit", system, unit, row, recent, affiliations, tgs, partners }`. `recent` entries are
`{ t, tg, alphaTag, secs }` (seconds rounded to 0.1 s); `affiliations` are `{ t, tg, alphaTag }`;
`tgs` are `{ tg, alphaTag, n }`; `partners` are `{ unit, alias, n }` (up to 24 partners). For an
unknown unit, `row` is `null` while the other lists are present where applicable (`radio-unit-7187.json`,
`radio-unit-missing.json`). `row.partners` in detail is empty because the row is built with the
partner-scan limit disabled; use top-level `partners`.

`talkgroups` uses the same `hours`/`limit` rules and returns `total` plus `TgRow[]`; fixture
`radio-talkgroups.json` shows `calls`/`secs` within the window, `totalCalls`, `hourly`, `encPct`,
`ciphers`, `site`/`siteCount` and `new`.

### Retention limits and startup consequence

Rows are evicted by least-recently-heard only after growing past `cap + floor(cap/10)` (then
trimmed toward the cap; ties at the cutoff can leave a little overshoot). `expire` removes rows
whose `last` is older than `now - caps.days * 86400`; `days: null` disables age expiry. The SQLite
store keeps each system's registry as JSON in `registry(system_id, whole)` and compacts appended
`registry_changes` after 96 entries.

**Changed decision:** the original startup assumption of fetching each system's *full retained
window* with one `units` query cannot hold in general. `units` accepts `hours` only up to **168**
(7 days), while `caps.days` defaults to **365** and `summary.units` counts every retained row.
Rows last heard 7–365 days ago are retained and counted in `summary.units`/`unit`, but `units`
will not return them. `summary.units` also can exceed `units`' `total` because the latter is
filtered by `hours`.

Startup plan for Milestone 2: fetch `summary` for totals and `caps`, then per system fetch
`units` with `hours: 168` and `limit: caps.radios ?? max(summary.units, 1)`. Treat the bulk table as
the last-7-days view; compare returned rows with `total` (limit truncation) and with
`summary.units` (older retained rows exist that bulk loading cannot enumerate). Single-unit
`radioQuery {what:"unit", system, key}` still retrieves any retained row by ID regardless of age,
and calls/history/edits feed known older units. Do not present the bulk 168-hour rows as the full
365-day retained roster, and do not claim truncation only when `rows.length === limit`.

## Unit names

### Data and matching rules

Wire name data uses `unitNames { type, system, unitNames: UnitName[] }` and
`unitNameEdited { system, unit, name, origin }`; rows are `{ unit: string, name: string,
origin? }` in order. `call srcList[].tag_ota` and the greeting `units` CSV / `unitAlias` events
carry OTA aliases. A unit names file loader accepts `0x`-prefixed hex IDs and stores them as
decimal strings, but on the wire/rows the recorder's matcher treats only trimmed decimal `u32`
strings as own rows; `0x…` rows are invalid there and name nothing.

Matching rules (verified in `crates/trunk-core/src/trunk/units.rs` and `client.js
userUnitName`/`withUnitName`, both tested against the upstream `unit_names.json` cases):

1. **Own row:** trimmed `unit` parses as decimal `u32`; an exact own row wins wherever it appears
   in the row list, even after patterns. If duplicate own rows exist, the first owns the ID.
   A row whose `name` is empty still owns its ID and produces an empty name (it does not fall
   through to patterns).
2. **Many rows** in list order, after own rows:
   - **Range** `a-b` with optional spaces around the ends; both ends inclusive, normalized
     `min(a,b)..=max(a,b)`. Range names are literal (no group substitution). Missing/extra dashes,
     non-decimal ends or values past `u32` are invalid/ignored.
   - **Digit pattern** of digits, `*` and `?`: `*` becomes `(\d*)` (any digits, including none),
     each run of consecutive `?` becomes one capture group `(\d{n})` (exactly `n` digits). Anchored
     `^...$`. Runs split into groups in order (e.g. `89?*` => `^89(\d)(\d*)$`).
   - **Regular expression** `/.../`: Rust `regex_lite` dialect. Groups may be named
     `(?P<name>...)` or `(?<name>...)`; lookahead/lookbehind, backreferences, invalid escapes and
     unbalanced expressions are refused and the row is ignored. Matching is anywhere unless
     anchored.
3. **Substitution** in pattern/regex names: `$1`, `\1`, `${1}` refer to capture groups; the
   longest digit sequence after `$`/`\` is the group number (`$10` is group 10, not group 1 +
   `0`); a missing/empty group becomes `""`; a `$` that does not name a group stays literal.
4. Spaces around `unit` and `name` are trimmed for matching/editing. Invalid rows are ignored
   for resolution (the file reader reports them separately).

The app resolver lives in Dart (`lib/domain/name_resolver.dart`) and must implement these rules
directly as pure functions; it does not call `client.unitName()` or rely on its JavaScript regex
translation (which intentionally approximates the Rust dialect). Use the upstream
`unit_names.json` cases as resolver/editor tests, plus the precedence cases below.

### App-owned precedence is independent of `unitNames.mode`

The recorder's `unitNames.mode` changes `UnitRow.alias`, `client.unitName()` and call `srcList[].tag`:
`user` (default) = own/pattern row else OTA alias; `ota` = nonempty OTA alias else row;
`user_only` = row only; `none` = no name. A live `ota`-mode system with edited rows and empty OTA
aliases returned the edited names in `alias`, proving `alias` is mode-combined, not a raw OTA
alias.

The app always resolves its own current name in this order, regardless of mode:

1. explicit own row (including an explicit empty name, which blocks inheritance in the editor's
   model);
2. first matching inherited row (range/digit pattern/regex) with substitution;
3. raw OTA alias if nonempty;
4. otherwise no name.

It returns the name **source** (`explicit`, `pattern`, `ota`, `none`) and the inherited value
separately. The editor's inherited preview resolves pattern rows + OTA alias without the own row,
so clearing an explicit name previews what will show through. The OTA alias stays visible as a
hint whenever present, and is not replaced by `UnitRow.alias`/`srcList[].tag`.

### Editing and disconnection

`edit_unit_names` and `client.withUnitName` agree:

- Trim the submitted name. Blank removes the existing own row if present (no-op if none); if
  duplicate own rows exist only the first matching own row is removed.
- Nonblank updates the existing own row in place, preserving its original `unit` string spacing.
  If the name is unchanged, the row and its `origin` stay unchanged. Nonblank with no own row
  inserts a new row **before the first pattern row** (where a pattern row is any row whose trimmed
  `unit` does not parse as a decimal `u32`, including invalid rows; if none, append at the end).
  The new/changed row gets `origin: { kind: "edited", at }`.
- `setUnitName` is `{ type:"setUnitName", system:<shortName>, unit:<number>, name:<string> }`.
  The server handles it off the async workers under the names lock: edits the row, enqueues the
  persisted unit names, tells the recording engine, and broadcasts `unitNameEdited` to all
  connected clients (this is the success acknowledgement; there is no separate reply). Errors are
  reported as an `error` message.

Live disconnect check: sending `setUnitName` and closing the WebSocket immediately did not cancel
the server-side edit. The edit applied and persisted, and the next connection's greeting
`unitNames` contained it. `client.js` does not have an automatic resend queue for pending edits,
and the app must not resend automatically either.

**App edit coordinator:** send once, then await matching `unitNameEdited` (or an `error`), with a
5-second timeout. On disconnect during a save, fail that save immediately, keep the draft open,
and never auto-resend. On reconnect, the greeting's `unitNames` replaces confirmed name rows;
update the confirmed catalogue (and merge a late `unitNameEdited`) without overwriting an open
draft. A retry is always a new user action.

## Access and session

### Fields and effective access

`GET /api/session` is open and returns:

- `auth`: signing in is enabled (`server.auth.enabled`).
- `access`: effective access for this request, `"control"`, `"listen"`, or `null` (must sign in).
- `user`: signed-in user name or `null`.
- `proxy`: signed in by a proxying server.
- `passkeys`: passkeys work on this request's port (built-in port on a supported origin).
- `passkeyOrigin` (optional): origin where passkeys work, sent from any port so another-origin
  page can link there.
- `ownPasskeys`, `apps`, `app` (optional, not needed for editing notices).
- `appSignIn`: browser-mediated app sign-in is available on this port; true only on the built-in
  port while signing in is enabled.

Optional fields are omitted when empty/absent. Fixture session files show the main states.

`hello` carries `access` and optional `user`, plus `version`, `platform`, `computer`,
`startedAt`, `api`, `configPath` (control only), `surveyBands`, `capabilities`. It has **no
`auth` field**. With signing in on, a WebSocket with no access is refused before it opens
(`client.session()` is how a page finds out why), so `hello` only arrives with a listen or control
effective access. When signing in is off, access is the port's access: built-in is always
`control`; an interface port gets its configured `listen` (default) or `control`.

When signing in is on, effective access is the lower of the port's access and the credential's
grant: anonymous gets `auth.anonymous` (none by default, or configured `listen`); a signed-in user
gets the lower of their role and the port's access. A listen-configured interface stays `listen`
even for a control-role user. The listen-access `config` message is redacted (withholds
`server.bind`, `allowedOrigins`, `interfaces`, `auth` users, `tls`, `advertise`, `macIcon`,
plugin settings, key sources and paths), so a listen page cannot read its own interface entry.

### Distinguishing listen interface vs signed-in listen user

What the fields can and cannot tell the app:

- **Signing in off (`auth: false`):** built-in is always control, so `access: "listen"` means
  the port itself (an interface) is configured listen-only. Changing the user/signing in cannot
  help; its owner must change the interface's access to control.
- **Signing in on, anonymous (`user: null`, usually `access: null`):** sign-in is needed. If
  `auth.anonymous` was configured to listen, access may be listen while still anonymous. Show the
  sign-in link; after signing in, re-read session. `passkeys`/`passkeyOrigin` tell whether a
  passkey option applies.
- **Signing in on, signed in (`user` non-null), `access: "listen"`:** both the interface cap and
  user role are candidates. `appSignIn: true` (or `passkeys: true`) identifies the built-in port
  while auth is on; the built-in port's cap is control, so the user's role is the only limit —
  signing in as a control-role user can help. With `appSignIn: false`, it is an interface port;
  session fields do **not** expose whether the interface itself is listen-only or control with a
  listen-role user. The app states what is known (current access, signed-in user, that editing
  needs control from both interface and user), offers `/signin` while `auth` is true, and explains
  the remaining condition: if signing in as a control-role user still leaves listen access, the
  interface itself is listen-only and its owner must change its access to control. If the notice
  knows this is an interface and auth is on, it can also mention changing interface access as the
  fallback immediately.

**Changed/clarified decision:** do not promise a session-field bit that distinguishes port access
from user role on an interface port; none exists in v0.9.0 (`hello.access` and `session.access`
both hold the effective minimum). Use the cases above rather than guessing. The refusal text a
listen connection receives if it attempts a control command does distinguish (“This interface may
only listen” vs “The user … may only listen”), but the read-only UI should not send mutations to
probe it.

### Detecting that signing in is available

Use `session.auth === true`, not route probing or `GET /signin` status: `/signin` returns HTTP 200
even when signing in is off, and `/api/session` is open in all states. When `auth` is true, link to
`/signin` on the current origin for token sign-in. If `passkeys` is true on this port, passkeys are
available there; if `passkeyOrigin` is present and differs from the current origin, passkey sign-in
links to `<passkeyOrigin>/signin` (passkey login routes return 403 on interface ports). The app
does not use `appSignIn` as the user sign-in link — it only means app OAuth sign-in via the
built-in port.

## Build toolchain

Selected toolchain (probed with a minimal Flutter Web project): **Flutter 3.47.5 stable**, **Dart
3.13.4**, framework revision `6a19cca564`, engine revision `af7e796e161ae0bb1ff0758c71a7105418bd9ded`.
Pin this version in CI/docs so the generated bootstrapper and flags stay known.

Build command:

```sh
flutter build web --release --no-web-resources-cdn --pwa-strategy=none
```

Findings from the generated output:

- `--no-web-resources-cdn` is still listed in `flutter build web --help`; it sets
  `useLocalCanvasKit: true` in `_flutter.buildConfig` (engine revision
  `af7e796e...`) and bundles local renderer files (`canvaskit/canvaskit.js`, `canvaskit.wasm`,
  `chromium/`, `webparagraph/`, `skwasm*`, `wimp*`) plus the local fallback font
  `assets/fonts/fallback/Roboto-Regular.ttf`, MaterialIcons/Cupertino fonts and `FontManifest.json`.
- `--pwa-strategy=none` is accepted but **deprecated and hidden** from `flutter build web --help`
  in 3.47.5. It generates an empty (0-byte) `flutter_service_worker.js` (useful so a previously
  installed worker can update to an empty worker) and omits service-worker cache generation. If a
  future Flutter removes/hides the flag entirely, verify whether the custom bootstrap alone still
  suppresses registration/workers before upgrading.
- The generated loader/engine JS still contains service-worker branches and constant fallback
  strings such as `https://www.gstatic.com/flutter-canvaskit` and `https://fonts.gstatic.com/s/`
  (from default configuration/docs text). Runtime configuration overrides the renderer and
  fallback bases. Service-worker registration happens only if `serviceWorkerSettings` is passed to
  `_flutter.loader.load`.

The app must provide a custom `web/flutter_bootstrap.js` template:

```js
{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
    fontFallbackBaseUrl: "assets/fonts/fallback/",
  },
});
```

Flutter copies this template into `build/web/flutter_bootstrap.js` with `_flutter.buildConfig`
injected. Because `load()` receives no `serviceWorkerSettings`, it skips service-worker
registration; the explicit local URLs keep CanvasKit and fallback fonts same-origin. Do not rely on
`--no-web-resources-cdn` alone for the bootstrap configuration or on the older flag name for
service workers.

Verification with headless Chrome against a plain static server of the probe build showed the
page's own requests all same-origin: `/`, `flutter_bootstrap.js`, `main.dart.js`, `assets/...`,
the local `canvaskit/chromium/canvaskit.js`/`.wasm`, local fonts/icons, and local fallback Roboto.
Headless Chrome itself also contacts browser update/time services, so the Milestone 1/6 request-log
smoke test must capture page/network requests (e.g. CDP) and ignore or disable browser background
services, failing on any cross-origin request initiated by the app. The app will keep this custom
bootstrap and verify the built output in the browser smoke test; no external runtime requests are
allowed.

# Milestone 3 decisions: formatting, query and preferences

- Display formatting is separate from search. MDC1200 units always display as uppercase prefixed
  HEX even in decimal mode; search still matches both decimal and HEX spellings regardless of the
  display format.
- Non-prefixed search checks names, the decimal ID and the HEX digits without `0x`; a `0x`-prefixed
  query checks only the prefixed HEX ID. This avoids a numeric query such as `0` matching every unit
  merely because every `0x` spelling starts with zero.
- Equal-name and equal-time sorts tie by numeric unit ID and then system id. Missing last-heard
  times always sort after known times in both directions.
- All Units preferences use one storage key (`trp-quick-edit.all-units`) and one versioned JSON
  value. Invalid fields fall back individually; an invalid version or top-level shape falls back to
  defaults. The system id is ignored when it is no longer configured, but survives a system rename.
  Writes are queued asynchronously so UI interaction is not blocked and rapid changes stay ordered.

# Milestone 4 decisions: All Units and editing

- The All Units table is a header row above a `ListView.builder` inside a horizontal
  `SingleChildScrollView` sized to at least the table column width. Headers stay visible during
  vertical scrolling and phone widths scroll horizontally instead of collapsing columns.
- The controller owns the merged `UnitCatalogue`, All Units preferences, session info and the
  single global edit lock. A `setUnitName` save succeeds only on a matching `unitNameEdited`
  (system id, unit and trimmed name), fails on an `error`, disconnect or a 5-second timeout, and
  updates the confirmed catalogue from every `unitNameEdited` even after a timeout or failure.
- The editor state machine (`lib/domain/edit_state.dart`) separates the confirmed explicit value,
  draft, submitted value, inherited preview and failure. Focus is tracked with one editor focus
  scope: pointer down on the action buttons claims the action before blur, Escape and X cancel
  without sending, Tab stays inside the scope, and leaving the scope commits once. At phone width
  the same editor opens in a full-width sheet.
- The bridge and Dart wrapper now expose `radioQuery`/`radioResult` so a greeting can load the
  registry summary and each system's bulk units view, and a single-unit lookup runs when an editor
  opens. Stored All Units preferences load before system configuration is known; an unknown system
  id is discarded once configured systems arrive.
- Disconnected and non-control states show persistent notices above the tabs. Editing is disabled
  when disconnected or without control access; the access notice explains the current access and
  user, links `/signin` when signing in is enabled, and distinguishes an interface-only limit from
  a user-role limit using the Milestone 0 session fields.

# Milestone 5 decisions: Live / Recent calls and playback

- Active calls come only from `status` recording entries, ordered newest first. The active elapsed
  time uses `status.nowS - startS`, and participants resolve through the shared catalogue's current
  names and ID formatting.
- A fresh greeting resets the calls snapshot, pagination cursor and dropped-call notices. Completed
  calls are newest first by start and path; duplicate site copies remain separate rows keyed by
  path, while the catalogue counts their shared transmission once.
- `Load older` reveals the next 100 greeting-history rows without a query, then pages with
  `callsQuery(cursor, limit: 100)`. Results merge by path in sort order and update the catalogue. A
  query error leaves loaded rows and the cursor intact and shows an error; dropped-call messages add
  a notice and remove a matching active call without removing completed calls.
- A concluded call updates the catalogue and replaces its active call in the same message handler,
  before listeners rebuild the frame.
- `PlaybackController` owns the single bridge audio element's Dart state: the active call path,
  playing flag, position, duration, pending seek and failed paths. Starting another call stops the
  previous one first; resuming and seeking reuse the position; click-to-seek uses the timeline
  fraction and starts playback.
- Missing audio comes from `entry.audio: false` or a bridge audio-element error. Both disable play
  and seeking, show a recording-failed label and keep the timeline blocks visible.
- Completed-call timelines scale to the available width with no fixed minimum; unit rows stay
  vertically reachable and labels truncate in a responsive label column. Clicking a unit row opens
  the shared `UnitNameEditor` sheet.

# Milestone 6 decisions: browser validation and recorder pass

- `tool/browser_smoke.mjs` now validates both the bridge contract and the built Flutter UI in
  Chromium. It enables Flutter's semantics tree, drives the real widgets (All Units inline editor
  and phone sheet, playback controls and timeline axis, Load older, notices and `/signin`), and
  inspects the fixture recorder's commands and the browser request log. All requests remain
  same-origin.
- `tool/test_recorder` supports scripted scenarios per page: session fixture and `hello`
  access/user, `setUnitName` success/error/timeout/disconnect with configurable delays, extra
  greeting history and a next cursor, and an older `callsQuery` page. The fixture client also
  exposes `setUnitNameMode()` and `kick(delayMs)` for browser tests; default behaviour is
  unchanged.
- Browser persistence was not wired into the web app: `AppController` defaulted to
  `MemoryPreferenceStorage`. Added a conditional preference-storage factory so the web build uses
  `BrowserPreferenceStorage` (`localStorage`) while Dart/widget tests use memory storage. The
  browser test now changes search, sort and HEX, reloads, and verifies the restored query.
- The `/signin` external navigation used a JS interop call to `location.href(...)`, which is not a
  function assignment. It now calls `location.assign(...)`; the browser test clicks `/signin` and
  verifies the same-origin path change.
- A real reconnect greeting briefly resets the catalogue, which previously unmounted an open
  inline editor and replaced its draft with the confirmed value. Open editor units are now
  preserved across the session reset and the virtual list looks up keyed rows by identity
  (`findChildIndexCallback`), so the draft survives until the greeting's `unitNames` updates the
  confirmed side. A widget regression test covers the greeting-reset path.
- Automated validation covers save success, protocol error with retry, five-second timeout with
  retry, disconnect during save with no automatic resend and retry after reconnect, read-only
  listen access with disabled editing and a working `/signin` link, built-UI playback/pause/seek/
  call switch and missing-audio state, Load older through the query cursor, persisted All Units
  preferences across reload, phone-width table and editor sheet, and reconnect notices.
- Manual live-recorder pass status: the `trunk-pro` binary was not installed in this development
  environment, so the live-recorder checklist could not be executed here. Before release, run
  `trunk-pro --ui build/web` and an installed `interface.json`, once with control and once with
  listen access, signed in and signed out. Verify from the checklist: name edits in another
  browser update this one live; duplicate site copies do not raise a unit's transmission count
  twice; old calls with missing audio stay readable and show the failed-recording state; and a
  recorder restart recovers the connection. These remain the recorder-only behaviours the fixture
  cannot fully prove.

# UI improvements 2 decisions

- New `concluded` calls are buffered in `CompletedCalls.pending` and only merge into the visible
  list when the user presses the header **Load N Calls** button, placed across from the Recent
  calls header; the list no longer shows a call-count label. The header is fixed above the
  scrolling list with a drop shadow, and greeting history remains the baseline visible page
  (100 calls). Pending calls deduplicate by path and reset on a fresh greeting.
- The visible list is capped at the newest 100 calls (`maxVisibleCalls`) until the user has
  requested older calls with **Load older** during the current greeting; once requested, the cap
  stays disabled until the next reset. Calls displaced by the cap move into the older-call queue
  so **Load older** can reveal them.
- Avoided talkgroups use stable `(systemId, talkgroupId)` keys (`TalkgroupKey`) and persist under
  `trp-quick-edit.avoided-talkgroups` as a versioned JSON value. Avoid filtering applies to
  greeting history, pending calls, query pages, new conclusions and the existing visible/queued
  lists; allowing a talkgroup again does not resurrect already-removed calls. The avoid control is
  available as a button on each call and as a searchable dropdown plus removable chips at the top
  of the Recent calls tab. The dropdown opens immediately, excludes already-avoided talkgroups,
  draws its options in an overlay below the field without pushing the call list, and supports
  arrow-key navigation, space/enter to select and escape to close. Newly added avoided chips pulse
  their background color once so the addition is visible.
- Call card subtitles show the system short name with a tooltip for the configured full name.
  The shared timeline reserves a label band above the axis for the call end time and, while a call
  is active (playing or paused), the current playback time above the scrubber.
- A top-level hardware-keyboard handler pauses a playing call on plain space, ignores key repeats,
  modifiers and editable text focus, and never resumes a paused call. The shared edit sheet pauses
  playback only when it was playing and resumes only when that sheet paused the call and it is
  still active and available after the sheet closes.
- `tool/browser_smoke.mjs` now covers pending/load-new scroll behavior, avoid buttons/picker/chips
  and reload persistence, short/full system names, timeline end/current labels, space pause and
  phone edit-sheet pause/resume.

# Milestone 7 decisions: release and listing

- The release workflow is adapted from `trunk-interface-template`. Because this is a Flutter build,
  `.github/workflows/release.yml` installs Flutter 3.47.5 and Node 24, repeats the CI checks, builds
  `build/web`, runs the browser smoke test against that build, and then packages it without
  rebuilding. The archive therefore contains the same build the tests exercised.
- `.github/package.sh` invokes `.github/package.mjs`, the Node implementation of the template's
  package script, pointed at `build/web` instead of `interface/`. It validates `interface.json`
  and the tag, excludes hidden build files such as `.last_build_id`, rejects symlinks and reserved
  `api/`/`calls/` paths, writes a deterministic `<id>-<version>.zip`, copies each listed screenshot
  to its own release file and writes `SHA256SUMS`. The workflow attests those files with build
  provenance and publishes them as a GitHub release.
- `build/web/interface.json` now includes the MIT license, repository/homepage URL and the
  screenshot list. The build script copies the checked-in screenshots from `web/screenshots/` and
  rejects missing or oversized images; `tool/capture_screenshots.mjs` retakes them from the fixture
  recorder at desktop and phone widths.
- The build retains the empty `flutter_service_worker.js` with no service-worker registration, so
  updates from an earlier install do not leave a stale service worker. CI now also runs
  `.github/package.sh` on every change to catch packaging errors before a tag.
- The repository belongs to `kylegibbons`, not the TrunkRecorder organization, so its registry
  entry uses the `community` tier. After tagging a release, the registry pull request runs
  `./add-release https://github.com/kylegibbons/trp-interface-quick-edit <tag> --tier community`
  and `./check interfaces/trp-quick-edit.json` in the TrunkRecorder/interfaces repository.
- The live-recorder manual pass from Milestone 6 remains outstanding because `trunk-pro` is not
  installed in this environment; run it before publishing the release.

# Dev prerelease decisions

- Pushes to the `dev` branch trigger the Release workflow automatically. It reads the stable
  `appVersion` there, selects the next minor version and appends `-dev.<run_number>` (for example
  `1.1.0-dev.12` during development after `1.0.0`), rewrites `lib/app/app_version.dart` in the
  runner so the header and `interface.json` agree, and packages the tested build as usual.
- The workflow publishes the release under the generated tag `v<version>` with `prerelease: true`.
  Tag pushes still use their own version, and a tag containing a prerelease suffix is also marked
  as a prerelease. The registry's `add-release` rejects prereleases, so only stable tags are listed.
- The browser smoke test reads the expected version from `build/web/interface.json` instead of
  hardcoding `v1.0.0`.
- Release tooling uses Node.js (`.github/release_version.mjs`, `.github/package.mjs`) and shell;
  Python is not used in repository scripts or workflows.
- Workflows use `actions/checkout@v7` because this repository uses SHA-256 Git objects and v4
  initializes a SHA-1 repository, which fails to fetch.

# Registry entry in releases

- Every release workflow run generates `dist/trp-quick-edit.json` with
  `.github/registry_entry.mjs` and attaches it as `trp-quick-edit.json`. The entry is built from
  `build/web/interface.json`, the packaged `SHA256SUMS`, the generated tag, the release commit and
  the repository URL, using the registry's field order and screenshot captions. The tier is
  `community` for this repository (the script derives `official` only for the TrunkRecorder
  organization).
- The registry entry is a standalone release asset, not part of the archive or `SHA256SUMS`; the
  archive remains the tested build and its provenance attestation still covers `dist/SHA256SUMS`.
  CI also generates and checks the entry after packaging.

# UI improvements 3 decisions

- Talkgroup labels for calls resolve in this order: the trimmed call `talkgroup_tag`, the live
  catalogue name for the call's system and talkgroup, then `Talkgroup <id>`. Frequency-like tags on
  conventional/analog calls defer to the catalogue name, and frequency-derived analog ids resolve
  their catalogue channel-name variants. Recent calls, the call details dialog and All Units call
  rows share this helper. Avoid entries stay keyed as `(systemId, talkgroupId)` in persistence and
  resolve their labels live from the catalogue (`Talkgroup <id>` / `System <id>` fallbacks), so a
  catalogue rename updates the avoided dialog. The controller tracks when the talkgroups catalogue
  has loaded; the avoid picker, avoided count button/dialog and Hide named calls filter stay visible
  but disabled until then, while per-card avoid buttons remain enabled.
- Avoided talkgroups are shown by an `Avoided: N` count button instead of chips. Its dialog lists
  avoided talkgroups sorted by label with a per-row **Allow** action (persists immediately; allowing
  the last entry closes the dialog), a **Clear all** button with a nested confirmation dialog, and
  **Close**. Cancel on the confirmation keeps the avoid dialog open; confirming clears and persists
  all avoids before closing. The count button pulses only when an avoid is actually added from the
  avoid picker or a call's avoid action, never on removal or a no-op. The avoid field width is
  computed once when the catalogue first loads from the longest catalogue label across all
  talkgroups (minimum 200 logical pixels, clamped to viewport width minus 24 px) and the overlay
  uses the same width; search and avoidance filtering do not shrink it.
- `Load N Calls` captures the pending paths before merging, replaces any previous highlights with
  only the captured paths that render in the resulting visible list, clears scroll anchoring and
  jumps the call list to the top after the frame. Highlights persist until the next load or until
  the call leaves the rendered list for any reason (clear, avoid filtering, reset, 100-call cap
  overflow into the queue, or Hide named calls filtering); they do not return later. Pending calls
  arriving while scrolled still leave the list anchored until the button is pressed.
- `Clear calls` clears the visible and queued calls, paging cursor and older error while retaining
  pending calls (plus active/dropped tracking), stops playback when its active path is gone, and
  advances a call-list generation that drops any stale in-flight response which would write calls,
  queue, cursor or pending. Its header action is enabled only when at least one call is in the
  visible list, including calls currently hidden by the rendering filter. The confirmation dialog
  pauses any playing call; Cancel resumes from the same position and keeps the calls, while Confirm
  clears and stops playback. The empty list shows the normal no-calls text; clearing retains the
  catalogue, dropped calls, unit histories and persisted avoids, and only a later Load N Calls adds
  pending calls back.
- `Hide named calls` is a session-only toggle, not persisted; it survives Clear calls and greeting
  resets, stays disabled until the catalogue loads, and keeps its session state across a greeting
  reset. It hides a call only when it has at least one source and every source resolves to an
  explicit own-row name on a known system; pattern/inherited/OTA-only names and empty sources do
  not count. Hidden calls remain in the data for pending counts, loading, avoiding and clearing;
  the hidden-call count appears only while the filter is active and counts calls hidden from the
  current visible list. If every call is filtered the list shows a specific all-hidden message,
  and `Load N Calls` stays enabled whenever pending calls exist.
- Call cards label duration as `Length <m:ss|h:mm:ss>` from `call_length_ms` (then
  `call_length`), or `Length —` when absent, and local 24-hour wall-clock `Started <time>` via
  `MaterialLocalizations.formatTimeOfDay`. At the wide breakpoint the talkgroup title, short system
  name and metadata share one heading line; narrow layouts keep title above system/metadata, and the
  talkgroup is never repeated in the subheading. Call details opens a scrollable dialog showing
  talkgroup name/id, short/full system name and id, full local start date/time, length, call and
  transmission ids (with placeholders), frequency when present, Emergency/Encrypted pills only when
  true, recording availability, path and resolved source units.
- Timeline axis ticks sit at unique transmission block starts (zero-length blocks and duplicate
  starts ignored; a first transmission within one second of the call start snaps to `0` and is not
  drawn as a separate tick). Hover within 8 logical pixels of a tick shows a separate snap
  indicator without moving the seek cursor until tap; taps within 8 px snap the seek target to that
  tick (ties choose the earlier start), while taps outside the threshold use the pointer time. Unit
  row labels and tooltips include the numeric radio ID in parentheses when known (`Medic 13 (7187)`
  style, using the configured decimal/HEX/MDC formatting), while block labels keep the base name.
- The fixture recorder's `extendedHistory` scenario adds a conventional `conv` system (id 9) and
  catalogue talkgroup 154325 `Analog Fire` plus an analog call with no `talkgroup_tag` and mixed
  explicit/OTA source units, alongside the existing named calls. `tool/browser_smoke.mjs` covers the
  avoid count dialog/removal/width stability, Load N Calls scroll-to-top and highlight lifecycle,
  Clear calls, Hide named calls, analog talkgroup naming, call details, metadata/heading layout,
  timeline snapping and TGID labels. Store screenshots are retaken from the fixture recorder after
  the UI changes and rewritten into `build/web`.
