const FIXTURE_FILES = {
  config: "greeting-config.json",
  unitNames: "greeting-unitNames.json",
  mdcUnits: "greeting-mdcUnits.json",
  history: "greeting-history.json",
  hello: "greeting-hello.json",
  talkgroups: "greeting-talkgroups.json",
  callsPage: "calls-result-page.json",
  callsPath: "calls-result-path.json",
  radioSummary: "radio-summary.json",
  radioUnits: "radio-units-hours-clamp-hi.json",
  radioTalkgroups: "radio-talkgroups.json",
  radioUnit: "radio-unit-7187.json",
  radioUnitMissing: "radio-unit-missing.json",
  scenario: "__scenario__.json",
};

async function loadFixture(name) {
  const response = await fetch(`/fixtures/${name}`, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`fixture ${name}: HTTP ${response.status}`);
  }
  return response.json();
}

/**
 * Test-only TrunkClient with the same public surface as /api/client.js.
 * It replays the sanitized protocol fixtures, answers callsQuery/session/
 * setUnitName locally, and can simulate a dropped connection and reconnect.
 */
export class TrunkClient {
  constructor(opts = {}) {
    this.opts = opts || {};
    this.connected = false;
    this.version = null;
    this.capabilities = [];
    this.access = null;
    this.user = null;
    this.config = null;
    this.configVersion = null;
    this.phase = { phase: "idle" };
    this.status = null;
    this.sources = [];
    this.calls = [];
    this.history = [];
    this.talkgroupRows = {};
    this.log = [];
    this.aliases = {};
    this.error = null;
    this.exited = false;

    this.commands = [];
    this.connectionTransitions = [];
    this.messageCount = 0;
    this.helloCount = 0;
    this.scenario = {
      unitNameMode: "success",
      unitNameDelayMs: 10,
      errorMessage: "Unit name rejected by recorder",
      reconnectDelayMs: 1500,
      historyExtra: 0,
      historyNext: null,
      callsQueryOlder: false,
      extendedHistory: false,
    };
    this._generatedCallId = 0;

    this._listeners = new Map();
    this._queue = [];
    this._timers = new Set();
    this._closed = false;
    this._generation = 0;
    this._fixtures = null;
    this._clientQueryId = 0;

    if (typeof window !== "undefined") {
      window.__trunkFixture = this;
    }

    this._loadFixtures()
      .then((fixtures) => {
        this._fixtures = fixtures;
        this.scenario = {
          ...this.scenario,
          ...(fixtures.scenario && typeof fixtures.scenario === "object"
            ? fixtures.scenario
            : {}),
        };
        if (!this._closed) {
          this._open();
        }
      })
      .catch((error) => {
        this.error = String(error);
      });
  }

  async _loadFixtures() {
    const entries = await Promise.all(
      Object.entries(FIXTURE_FILES).map(async ([key, name]) => [
        key,
        await loadFixture(name),
      ]),
    );
    return Object.fromEntries(entries);
  }

  on(type, listener) {
    let set = this._listeners.get(type);
    if (!set) {
      set = new Set();
      this._listeners.set(type, set);
    }
    set.add(listener);
    return () => {
      set.delete(listener);
    };
  }

  _emit(type, payload) {
    const set = this._listeners.get(type);
    if (!set) {
      return;
    }
    for (const listener of [...set]) {
      listener(payload);
    }
  }

  _later(callback, delayMs) {
    const timer = setTimeout(() => {
      this._timers.delete(timer);
      callback();
    }, delayMs);
    this._timers.add(timer);
  }

  _clearTimers() {
    for (const timer of this._timers) {
      clearTimeout(timer);
    }
    this._timers.clear();
  }

  _open(delayMs = 20) {
    if (this._closed) {
      return;
    }
    const generation = ++this._generation;
    this._later(() => {
      if (this._closed || generation !== this._generation) {
        return;
      }
      this._greet(generation);
    }, delayMs);
  }

  _greet(generation) {
    if (
      this._closed ||
      generation !== this._generation ||
      !this._fixtures
    ) {
      return;
    }
    const fixtures = this._fixtures;
    this._dispatchMessage(this._greetingConfig(fixtures.config));
    this._dispatchMessage(structuredClone(fixtures.unitNames));
    this._dispatchMessage(structuredClone(fixtures.mdcUnits));
    this._dispatchMessage(structuredClone(fixtures.talkgroups));
    if (this.scenario.extendedHistory) {
      this._dispatchMessage({
        type: "talkgroups",
        system: "conv",
        talkgroups: [
          {
            number: 154325,
            mode: "Analog",
            alphaTag: "Analog Fire",
            description: "Analog Fire",
            tag: "Fire",
            priority: 1,
            ignore: false,
          },
        ],
      });
    }
    this._dispatchMessage(this._historyMessage(fixtures.history));
    this.connected = true;
    const hello = structuredClone(fixtures.hello);
    if (this.scenario.helloAccess != null) {
      hello.access = this.scenario.helloAccess;
    }
    if (this.scenario.helloUser != null) {
      hello.user = this.scenario.helloUser;
    }
    this._dispatchMessage(hello);
    this._emit("change", this);
    this._emitConnection(true);
    this._flushQueue();
  }

  _greetingConfig(base) {
    const message = structuredClone(base);
    if (!this.scenario.extendedHistory) {
      return message;
    }
    const config = message.config || (message.config = {});
    const conventional = Array.isArray(config.conventional)
      ? config.conventional
      : (config.conventional = []);
    if (!conventional.some((system) => system.shortName === "conv")) {
      conventional.push({
        id: 9,
        shortName: "conv",
        name: "Conventional",
        type: "conventional",
        enabled: true,
        channels: [],
      });
    }
    return message;
  }

  _analogCallEntry() {
    const entries = this._fixtures.history.entries || [];
    const template =
      entries.find((entry) => entry.audio !== false) ?? entries[0];
    if (!template) {
      return null;
    }
    const entry = structuredClone(template);
    const startMs = 1798465000000;
    entry.path = "conv/2026/12/28/201-1798465000_154325000";
    entry.audio = true;
    entry.json = true;
    entry.record = entry.record || {};
    const record = entry.record;
    record.call_num = 4;
    record.transmission_id = "test-conv-657-1798465000000";
    record.system_id = 9;
    record.short_name = "conv";
    record.site = "Channel 1";
    record.site_id = 10;
    record.start_time = 1798465000;
    record.stop_time = 1798465004;
    record.start_time_ms = startMs;
    record.stop_time_ms = startMs + 4000;
    record.call_length = 4;
    record.call_length_ms = 4000;
    record.talkgroup = 154325;
    delete record.talkgroup_tag;
    delete record.talkgroupTag;
    delete record.talkgroup_description;
    record.freq = 154325000;
    record.system_type = "conventional";
    record.audio_type = "analog";
    record.voice_mode = "analog";
    delete record.copies;
    record.freqList = [
      {
        freq: 154325000,
        time: 1798465000,
        pos: 0,
        len: 4,
        error_count: 0,
        spike_count: 0,
      },
    ];
    record.errorList = [];
    record.srcList = [
      {
        src: 657,
        time: 1798465000,
        pos: 0,
        emergency: 0,
        encrypted: 0,
        duplex: 0,
        mode: 0,
        priority: 0,
        signal_system: "",
        tag: "",
        tag_ota: "Alpha 657",
      },
      {
        src: 7187,
        time: 1798465001.5,
        pos: 1.5,
        emergency: 1,
        encrypted: 0,
        duplex: 0,
        mode: 0,
        priority: 0,
        signal_system: "MDC1200",
        tag: "Medic 13",
        tag_ota: "OTA 7187",
      },
      {
        src: 657,
        time: 1798465002.5,
        pos: 2.5,
        emergency: 0,
        encrypted: 0,
        duplex: 0,
        mode: 0,
        priority: 0,
        signal_system: "",
        tag: "",
        tag_ota: "Alpha 657",
      },
    ];
    return entry;
  }

  _historyMessage(base) {
    const message = structuredClone(base);
    const entries = Array.isArray(message.entries)
      ? [...message.entries]
      : [];
    const template = entries.find((entry) => entry.audio !== false) ?? entries[0];
    const extra = Math.max(0, Number(this.scenario.historyExtra) || 0);
    if (template && extra > 0) {
      for (let index = 0; index < extra; index += 1) {
        const entry = structuredClone(template);
        const startMs = 1798380000000 - index * 60000;
        entry.path = `test/2026/12/27/${200 + index}-${Math.floor(startMs / 1000)}_851000000`;
        entry.audio = true;
        entry.record = entry.record || {};
        entry.record.call_num = 200 + index;
        entry.record.transmission_id = `test-archived-${index}-${startMs}`;
        entry.record.start_time = Math.floor(startMs / 1000);
        entry.record.stop_time = Math.floor(startMs / 1000) + 4;
        entry.record.start_time_ms = startMs;
        entry.record.stop_time_ms = startMs + 4000;
        entry.record.call_length = 4;
        entry.record.call_length_ms = 4000;
        entry.record.talkgroup_tag = `Archived ${index + 1}`;
        entries.push(entry);
      }
    }
    if (this.scenario.extendedHistory) {
      const analog = this._analogCallEntry();
      if (analog) {
        entries.push(analog);
      }
    }
    message.entries = entries;
    if (this.scenario.historyNext != null) {
      message.next = this.scenario.historyNext;
    }
    return message;
  }

  _olderCallsPage() {
    const template =
      this._fixtures.history.entries.find(
        (entry) => entry.audio !== false,
      ) ?? this._fixtures.history.entries[0];
    const entry = structuredClone(template);
    const startMs = 1798290000000;
    entry.path = "test/2026/12/26/300-1798290000_851000000";
    entry.audio = true;
    entry.record = entry.record || {};
    entry.record.call_num = 300;
    entry.record.transmission_id = "test-query-older-300";
    entry.record.start_time = 1798290000;
    entry.record.stop_time = 1798290004;
    entry.record.start_time_ms = startMs;
    entry.record.stop_time_ms = startMs + 4000;
    entry.record.call_length = 4;
    entry.record.call_length_ms = 4000;
    entry.record.talkgroup_tag = "Archived Query";
    return { entries: [entry], next: null };
  }

  _dispatchMessage(message) {
    if (!message || typeof message !== "object") {
      return;
    }
    if (message.type === "hello") {
      this.helloCount += 1;
      this.version = message.version ?? null;
      this.capabilities = Array.isArray(message.capabilities)
        ? [...message.capabilities]
        : [];
      this.access = message.access ?? null;
      this.user = message.user ?? null;
    } else if (message.type === "config") {
      this.config = message.config ?? null;
      this.configVersion = message.version ?? null;
    } else if (message.type === "history") {
      this.history = Array.isArray(message.entries) ? [...message.entries] : [];
    } else if (message.type === "talkgroups") {
      this.talkgroupRows[message.system ?? ""] = Array.isArray(
        message.talkgroups,
      )
        ? [...message.talkgroups]
        : [];
    } else if (message.type === "concluded") {
      const entry = message.entry;
      if (entry && entry.path) {
        this.history = [entry, ...this.history.filter((item) => item.path !== entry.path)];
      }
    }
    this.messageCount += 1;
    this._emit("message", message);
    this._emit(message.type, message);
  }

  _emitConnection(connected) {
    this.connectionTransitions.push(connected);
    this._emit("connection", connected);
  }

  _flushQueue() {
    const pending = this._queue.splice(0, this._queue.length);
    for (const message of pending) {
      this._dispatchCommand(message);
    }
  }

  send(message) {
    if (this._closed || !message || typeof message !== "object") {
      return;
    }
    this.commands.push({ ...message });
    if (!this.connected) {
      this._queue.push(message);
      return;
    }
    this._dispatchCommand(message);
  }

  _dispatchCommand(message) {
    if (message.type === "setUnitName") {
      const generation = this._generation;
      const mode = this.scenario.unitNameMode || "success";
      const delay = Math.max(
        0,
        Number(this.scenario.unitNameDelayMs ?? 10),
      );
      if (mode === "timeout") {
        return;
      }
      if (mode === "disconnect") {
        const reconnectDelay = Math.max(
          0,
          Number(this.scenario.reconnectDelayMs ?? 1500),
        );
        this._later(() => {
          if (
            this._closed ||
            generation !== this._generation ||
            !this.connected
          ) {
            return;
          }
          this._drop("lost", reconnectDelay);
        }, delay);
        return;
      }
      if (mode === "error") {
        this._later(() => {
          if (
            this._closed ||
            generation !== this._generation ||
            !this.connected
          ) {
            return;
          }
          this._dispatchMessage({
            type: "error",
            message:
              this.scenario.errorMessage ?? "Unit name rejected by recorder",
          });
        }, delay);
        return;
      }
      this._later(() => {
        if (this._closed || generation !== this._generation || !this.connected) {
          return;
        }
        this._dispatchMessage({
          type: "unitNameEdited",
          system: message.system,
          unit: message.unit,
          name: message.name,
          origin: {
            kind: "edited",
            at: Math.floor(Date.now() / 1000),
          },
        });
      }, delay);
      return;
    }
    if (message.type === "radioQuery") {
      const generation = this._generation;
      this._later(() => {
        if (this._closed || generation !== this._generation || !this.connected) {
          return;
        }
        let base;
        if (message.what === "summary") {
          base = structuredClone(this._fixtures.radioSummary);
        } else if (message.what === "units") {
          base = structuredClone(this._fixtures.radioUnits);
        } else if (message.what === "talkgroups") {
          base = structuredClone(this._fixtures.radioTalkgroups);
        } else if (message.what === "unit") {
          const unit = message.key ?? message.unit;
          const detail = structuredClone(this._fixtures.radioUnit);
          if (Number(unit) === Number(detail.unit)) {
            base = detail;
          } else {
            base = structuredClone(this._fixtures.radioUnitMissing);
          }
          base.system = message.system ?? base.system;
          base.unit = unit;
          base.what = "unit";
        } else {
          base = {
            type: "radioResult",
            what: message.what,
            system: message.system,
            row: null,
          };
        }
        this._dispatchMessage({
          ...base,
          id: message.id == null ? null : String(message.id),
        });
      }, 10);
      return;
    }
    if (message.type === "callsQuery") {
      const generation = this._generation;
      this._later(() => {
        if (this._closed || generation !== this._generation || !this.connected) {
          return;
        }
        let base;
        if (this._isFilteredCallsQuery(message)) {
          base = {
            type: "callsResult",
            ...this._filteredCallsPage(message),
          };
        } else if (this.scenario.callsQueryOlder && message.cursor) {
          base = {
            type: "callsResult",
            ...this._olderCallsPage(),
          };
        } else {
          base = message.path
            ? structuredClone(this._fixtures.callsPath)
            : structuredClone(this._fixtures.callsPage);
        }
        this._dispatchMessage({
          ...base,
          id: message.id == null ? null : String(message.id),
        });
      }, 10);
    }
  }

  _isFilteredCallsQuery(message) {
    return (
      message.system != null ||
      message.unit != null ||
      message.talkgroup != null ||
      message.from != null ||
      message.to != null
    );
  }

  _callMatchesQuery(entry, query) {
    const record = entry && typeof entry === "object" ? entry.record || {} : {};
    if (query.system != null) {
      const system = String(query.system);
      const configured = Array.isArray(this.config?.systems)
        ? this.config.systems.find((item) => item.shortName === system)
        : null;
      const shortName = record.short_name;
      const systemId = Number(record.system_id ?? record.systemId);
      if (shortName != null) {
        if (String(shortName) !== system) {
          return false;
        }
      } else if (!configured || systemId !== Number(configured.id)) {
        return false;
      }
    }
    if (query.talkgroup != null) {
      const talkgroup = Number(record.talkgroup ?? record.talkgroup_id);
      if (talkgroup !== Number(query.talkgroup)) {
        return false;
      }
    }
    if (query.unit != null) {
      const unit = Number(query.unit);
      const sources = Array.isArray(record.srcList) ? record.srcList : [];
      if (!sources.some((source) => Number(source.src) === unit)) {
        return false;
      }
    }
    const startSeconds = Number(record.start_time ?? record.startTime ?? 0);
    if (query.from != null && startSeconds < Number(query.from)) {
      return false;
    }
    if (query.to != null && startSeconds > Number(query.to)) {
      return false;
    }
    return true;
  }

  _callStartMs(entry) {
    const record = entry && typeof entry === "object" ? entry.record || {} : {};
    if (record.start_time_ms != null) {
      return Number(record.start_time_ms);
    }
    if (record.startTimeMs != null) {
      return Number(record.startTimeMs);
    }
    if (record.start_time != null) {
      return Number(record.start_time) * 1000;
    }
    return 0;
  }

  _filteredCallsPage(query) {
    const matches = (this.history || [])
      .filter((entry) => this._callMatchesQuery(entry, query))
      .slice()
      .sort((a, b) => {
        const byTime = this._callStartMs(b) - this._callStartMs(a);
        if (byTime !== 0) {
          return byTime;
        }
        return String(a.path ?? "").localeCompare(String(b.path ?? ""));
      });
    const rawLimit = Number(query.limit);
    const limit = Number.isFinite(rawLimit) && rawLimit > 0
      ? Math.floor(rawLimit)
      : 100;
    let offset = 0;
    if (typeof query.cursor === "string" && query.cursor.startsWith("unit-page:")) {
      const parsed = Number(query.cursor.slice("unit-page:".length));
      if (Number.isFinite(parsed) && parsed >= 0) {
        offset = Math.floor(parsed);
      }
    }
    const entries = matches.slice(offset, offset + limit);
    const nextOffset = offset + entries.length;
    return {
      entries,
      next: nextOffset < matches.length ? `unit-page:${nextOffset}` : null,
    };
  }

  /** Smoke-test helper: emit a new concluded call newer than the fixtures. */
  pushConcludedCall({ path, startMs, tag, callNum, talkgroup } = {}) {
    if (this._closed || !this._fixtures) {
      return null;
    }
    const baseEntries = this._fixtures.history.entries || [];
    const template =
      baseEntries.find((entry) => entry.audio !== false) ?? baseEntries[0];
    if (!template) {
      return null;
    }
    const index = this._generatedCallId++;
    const whenMs = startMs ?? 1798470000000 + index * 60000;
    const number = callNum ?? 900 + index;
    const entry = structuredClone(template);
    entry.path =
      path ??
      `test/2026/12/28/${number}-${Math.floor(whenMs / 1000)}_851000000`;
    entry.audio = true;
    entry.record = entry.record || {};
    entry.record.call_num = number;
    entry.record.transmission_id = `test-live-${number}-${whenMs}`;
    entry.record.start_time = Math.floor(whenMs / 1000);
    entry.record.stop_time = Math.floor(whenMs / 1000) + 4;
    entry.record.start_time_ms = whenMs;
    entry.record.stop_time_ms = whenMs + 4000;
    entry.record.call_length = 4;
    entry.record.call_length_ms = 4000;
    if (talkgroup != null) {
      entry.record.talkgroup = Number(talkgroup);
    }
    entry.record.talkgroup_tag = tag ?? "Live Call";
    this._dispatchMessage({ type: "concluded", entry });
    return entry;
  }

  setUnitName(system, unit, name) {
    this.send({ type: "setUnitName", system, unit, name });
  }

  setUnitNames(system, rows, from) {
    this.send({ type: "setUnitNames", system, unitNames: rows, from });
  }

  queryCalls(query = {}) {
    const id = `client-${++this._clientQueryId}`;
    return new Promise((resolve) => {
      const off = this.on("callsResult", (message) => {
        if (String(message.id) === id) {
          off();
          resolve({
            entries: message.entries || [],
            next: message.next,
            error: message.error,
          });
        }
      });
      this.send({ ...query, type: "callsQuery", id });
    });
  }

  async session() {
    const response = await fetch("/api/session", { cache: "no-store" });
    if (!response.ok) {
      throw new Error(`session request failed: HTTP ${response.status}`);
    }
    return response.json();
  }

  callUrl(entry, format = "wav") {
    const path =
      entry && typeof entry === "object" ? entry.path : String(entry || "");
    if (!path) {
      throw new Error("callUrl needs an entry with a path");
    }
    const encoded = String(path)
      .split("/")
      .map((segment) => encodeURIComponent(segment))
      .join("/");
    const extension =
      format === "json" || format === "m4a" || format === "wav"
        ? format
        : String(format || "wav");
    const url = new URL(
      `/calls/${encoded}.${extension}`,
      window.location.origin,
    );
    if (this.opts && this.opts.token) {
      url.searchParams.set("token", this.opts.token);
    }
    return url.href;
  }

  close() {
    this._closed = true;
    this._generation += 1;
    this._clearTimers();
    this._queue.length = 0;
    const wasConnected = this.connected;
    this.connected = false;
    this.access = null;
    this.user = null;
    if (wasConnected) {
      this._emitConnection(false);
    }
  }

  /** Test helper: override the setUnitName outcome on this page. */
  setUnitNameMode(mode, options = {}) {
    this.scenario.unitNameMode = mode;
    if (options.delayMs != null) {
      this.scenario.unitNameDelayMs = options.delayMs;
    }
    if (options.errorMessage != null) {
      this.scenario.errorMessage = options.errorMessage;
    }
    if (options.reconnectDelayMs != null) {
      this.scenario.reconnectDelayMs = options.reconnectDelayMs;
    }
  }

  _drop(reason, reconnectDelayMs = 80) {
    if (this._closed) {
      return false;
    }
    this._clearTimers();
    const reconnectGeneration = ++this._generation;
    const wasConnected = this.connected;
    this.connected = false;
    this.access = null;
    this.user = null;
    if (wasConnected) {
      this._emitConnection(false);
    }
    this._emit("closed", reason);
    if (reconnectDelayMs != null) {
      this._later(() => {
        if (this._closed || reconnectGeneration !== this._generation) {
          return;
        }
        this._greet(reconnectGeneration);
      }, Math.max(0, reconnectDelayMs));
    }
    return wasConnected;
  }

  /** Smoke-test helper: drop the connection and reconnect after a pause. */
  kick(reconnectDelayMs = 80) {
    if (this._closed || !this.connected) {
      return false;
    }
    return this._drop("lost", reconnectDelayMs);
  }
}
