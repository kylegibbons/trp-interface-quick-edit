# Protocol fixtures

Sanitized responses captured from a trunk-pro 0.9.0 recorder during Milestone 0 (see
[`docs/decisions.md`](../../docs/decisions.md)). They are test inputs, not recorder state.

## Provenance and sanitization

- The greeting, calls and registry fixtures come from an isolated Linux recorder running trunk-pro
  0.9.0 with synthetic radio systems, calls and registry rows seeded into its own data directories.
  No real radio traffic or personal data is included.
- Recorder paths, host names and port numbers were replaced with neutral placeholders. The session
  fixtures below were synthesized from the verified v0.9.0 response shapes and server tests, using
  placeholder user names.
- No access tokens, cookies, password hashes, keys or sign-in state are present.
- `id` values in query results are arbitrary query correlation ids; `next` and cursor values use
  the fixture's synthetic call paths.

## Fixtures

### Greeting and name data

- `greeting-hello.json`: `hello` for a control connection with signing in off. `computer` and
  `configPath` are neutral placeholders; `access` is `"control"`. Note `hello` has no `auth` field.
- `greeting-config.json`: the `config` greeting for a control connection. `recording.captureDir` and
  `server.interfaces.wall.path` are neutral placeholders. The system `test` has `unitNames.mode`
  set to `"ota"`.
- `greeting-unitNames.json`: system `test`'s edited own name rows from the greeting's `unitNames`
  message. Both rows have `origin.kind: "edited"`.
- `greeting-mdcUnits.json`: `mdcUnits` for system `test`. `4003` is outside the 24-hour registry
  window but is still included.
- `greeting-talkgroups.json`: `talkgroups` for system `test`, naming talkgroups `101` (Fire
  Dispatch) and `102` (Ops), matching the names in the registry fixtures.
- `greeting-history.json`: `history` with three completed calls, newest first:
  - one JSON-only call (`102-...`) with `audio: false`, `json: true`, empty `srcList`;
  - two copies of the same transmission (`101-...3735` and `101-...3736`) sharing
    `transmission_id` `test-101-7187-1798463735000`, with `copies` showing a duplicate site and a
    preferred copy, and the same `srcList` in both.
  - The `101` call's `srcList` has repeated talker `7187` at positions `0` and `3.25`, and talker
    `1795` at `1.75`. `7187` has `signal_system: "MDC1200"`, `tag: "Stale Tag"`, and
    `tag_ota: "OTA 7187"`.

### Calls queries

- `calls-result-page.json`: `callsQuery` result with `limit: 1`, showing `next` cursor encoding and
  the JSON-only call with `audio: false`.
- `calls-result-path.json`: `callsQuery` by `path`, returning one duplicate copy with `audio: true`.
- The fixture client also answers filtered `callsQuery` requests (`system`, `unit`, `talkgroup`,
  `from`, `to`) from the greeting history and paginates them with synthetic `unit-page:<offset>`
  cursors, so expanded unit details can use the same fixture data.

### Radio registry queries

- `radio-summary.json`: `what: "summary"` with global `caps` and system `test` summary. Counts
  include all retained units (`units: 5`) while `units24h` is `4` and `units1h` is `3`.
- `radio-summary-hours-ignored.json`: the same summary with `hours` supplied; summary ignores it.
- `radio-units-default.json`: `what: "units"` with default `hours: 24`, `total: 4`, ordered by
  `lastTx` then `last`. Includes a unit with `lastTx: null`, `affT: null`, and `reg: null`.
- `radio-units-1h.json`: `what: "units"`, `hours: 1`, `total: 3`.
- `radio-units-limit1.json`: `what: "units"`, `limit: 1`, `total: 4`, one row returned.
- `radio-units-hours-clamp-hi.json`: `what: "units"`, `hours: 168` echoed; includes the older
  unit `4003`.
- `radio-units-hours-clamp-lo.json`: `what: "units"`, `hours: 1` echoed.
- `radio-unit-7187.json`: `what: "unit"` detail including `row`, `recent`, `affiliations`, `tgs`
  and `partners`. Its `row.partners` is empty while top-level `partners` has one entry.
- `radio-unit-missing.json`: `what: "unit"` for an unknown unit, with `row: null`.
- `radio-missing-system.json`: `what: "units"` without `system`, answering `error: "which system?"`.
- `radio-unknown-system.json`: `what: "units"` for an unknown system, with `rows: []`.
- `radio-talkgroups.json`: `what: "talkgroups"`, showing `TgRow` fields such as `calls`, `totalCalls`,
  `hourly`, `secs`, `encPct` and `ciphers`.

### Session states

Shapes verified against the live recorder and v0.9.0 server tests; names and ports are placeholders.

- `session-auth-off-builtin.json`: auth off, built-in port: `access: "control"`, `auth: false`.
- `session-auth-off-listen.json`: auth off, listen interface: `access: "listen"`, `auth: false`.
- `session-auth-on-builtin-anonymous.json`: auth on, built-in port, not signed in: `access: null`,
  `auth: true`, `appSignIn: true`.
- `session-auth-on-builtin-passkeys.json`: same, on a passkey-capable origin: `passkeys: true` and
  `passkeyOrigin` present.
- `session-auth-on-builtin-signed-in.json`: auth on, built-in port, signed in: `access: "control"`,
  `user: "operator"`, `appSignIn: true`.
- `session-auth-on-listen-anonymous.json`: auth on, listen interface, not signed in: `access: null`,
  `passkeys: false`, `appSignIn: false`, `passkeyOrigin` present.
- `session-auth-on-listen-signed-in.json`: auth on, listen interface, signed in as a listen-role
  user: `access: "listen"`, `user: "operator"`, `appSignIn: false`.
