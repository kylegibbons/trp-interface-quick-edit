import { TrunkClient } from "/api/client.js";

function safeStringify(value) {
  try {
    return JSON.stringify(value);
  } catch (error) {
    return JSON.stringify({
      type: "error",
      message: `Could not serialize bridge event: ${String(error)}`,
    });
  }
}

/**
 * Owns the recorder connection, forwards recorder messages and audio-element
 * events to Dart, and exposes a small command surface to Dart.
 *
 * It deliberately does not resolve unit names, merge units, lay out timelines
 * or sort/filter calls.
 */
export class TrunkBridge {
  constructor(options = {}) {
    this._options = options || {};
    this._client = null;
    this._unsubscribe = [];
    this._listeners = new Set();
    this._pendingEvents = [];
    this._hello = null;
    this._connected = false;
    this._audio = null;
    this._audioCallId = null;

    this._onAudio = {
      loadedmetadata: () => this._emitAudio("loadedmetadata"),
      durationchange: () => this._emitAudio("durationchange"),
      timeupdate: () => this._emitAudio("timeupdate"),
      play: () => this._emitAudio("play"),
      playing: () => this._emitAudio("playing"),
      pause: () => this._emitAudio("pause"),
      ended: () => this._emitAudio("ended"),
      seeking: () => this._emitAudio("seeking"),
      seeked: () => this._emitAudio("seeked"),
      error: () => this._emitAudio("error", { error: this._audioError() }),
    };
  }

  // State mirrors, useful while debugging and in browser tests.
  get connected() {
    return this._connected;
  }

  get access() {
    return this._client && this._client.access != null
      ? this._client.access
      : null;
  }

  get user() {
    return this._client && this._client.user != null ? this._client.user : null;
  }

  get hello() {
    return this._hello;
  }

  addEventListener(listener) {
    if (typeof listener !== "function") {
      throw new TypeError("listener must be a function");
    }
    this._listeners.add(listener);
    if (this._pendingEvents.length > 0) {
      const pending = this._pendingEvents.splice(0, this._pendingEvents.length);
      for (const event of pending) {
        this._callListener(listener, event);
      }
    }
    return () => {
      this._listeners.delete(listener);
    };
  }

  removeEventListener(listener) {
    this._listeners.delete(listener);
  }

  setEventListener(listener) {
    this._listeners.clear();
    return this.addEventListener(listener);
  }

  _callListener(listener, event) {
    try {
      listener(event);
    } catch (error) {
      // A failing listener must not stop the bridge or other listeners.
      if (typeof console !== "undefined" && console.error) {
        console.error("trpBridge listener failed", error);
      }
    }
  }

  _emit(event) {
    const json = safeStringify(event);
    if (this._listeners.size === 0) {
      this._pendingEvents.push(json);
      return;
    }
    for (const listener of [...this._listeners]) {
      this._callListener(listener, json);
    }
  }

  connect(options = {}) {
    if (this._client) {
      return;
    }
    const clientOptions = {
      ...(this._options.clientOptions || {}),
      ...(options || {}),
    };
    delete clientOptions.createClient;
    const factory =
      this._options.createClient ||
      ((opts) => new TrunkClient(opts));
    const client = factory(clientOptions);
    this._client = client;
    this._connected = false;
    this._hello = null;

    const onMessage = (message) => {
      if (this._client !== client) {
        return;
      }
      if (message && message.type === "hello") {
        this._hello = {
          ...message,
          access: message.access ?? null,
          user: message.user ?? null,
        };
      }
      this._emit({ type: "message", message });
    };
    const onConnection = (connected) => {
      if (this._client !== client) {
        return;
      }
      this._connected = Boolean(connected);
      this._emit({
        type: "connection",
        connected: this._connected,
        access: this._connected ? client.access ?? null : null,
        user: this._connected ? client.user ?? null : null,
      });
    };
    const onClosed = (reason) => {
      if (this._client !== client) {
        return;
      }
      this._emit({ type: "closed", reason: reason == null ? null : String(reason) });
    };

    if (typeof client.on === "function") {
      const offMessage = client.on("message", onMessage);
      const offConnection = client.on("connection", onConnection);
      const offClosed = client.on("closed", onClosed);
      for (const off of [offMessage, offConnection, offClosed]) {
        if (typeof off === "function") {
          this._unsubscribe.push(off);
        }
      }
    }
  }

  disconnect() {
    this._stopAudio();
    const client = this._client;
    this._client = null;
    for (const off of this._unsubscribe.splice(0)) {
      try {
        off();
      } catch (_) {
        // ignore a stale unsubscribe callback
      }
    }
    if (client) {
      try {
        client.close();
      } catch (_) {
        // closing an already closed connection is harmless
      }
    }
    const wasConnected = this._connected;
    this._connected = false;
    this._hello = null;
    if (wasConnected) {
      this._emit({
        type: "connection",
        connected: false,
        access: null,
        user: null,
      });
    }
  }

  dispose() {
    this.disconnect();
    this._listeners.clear();
    this._pendingEvents.length = 0;
    this._destroyAudio();
  }

  _requireClient() {
    if (!this._client) {
      throw new Error("recorder bridge is not connected");
    }
    return this._client;
  }

  setUnitName(system, unit, name) {
    const client = this._requireClient();
    const numericUnit = Number(unit);
    if (typeof client.setUnitName === "function") {
      client.setUnitName(String(system), numericUnit, String(name));
    } else {
      client.send({
        type: "setUnitName",
        system: String(system),
        unit: numericUnit,
        name: String(name),
      });
    }
  }

  callsQuery(id, queryJson) {
    this._sendQuery("callsQuery", id, queryJson);
  }

  radioQuery(id, queryJson) {
    this._sendQuery("radioQuery", id, queryJson);
  }

  _sendQuery(type, id, queryJson) {
    const client = this._requireClient();
    const query =
      typeof queryJson === "string"
        ? JSON.parse(queryJson)
        : queryJson && typeof queryJson === "object"
          ? queryJson
          : {};
    const message = {
      ...query,
      type,
      id: String(id),
    };
    client.send(message);
  }

  async session() {
    try {
      const client = this._requireClient();
      const session = await client.session();
      return JSON.stringify({ ok: true, session });
    } catch (error) {
      return JSON.stringify({
        ok: false,
        error: error == null ? "session request failed" : String(error),
      });
    }
  }

  callUrl(entryJson, format = "wav") {
    const client = this._requireClient();
    const entry =
      typeof entryJson === "string" ? JSON.parse(entryJson) : entryJson;
    const formatName =
      format == null || format === "" ? "wav" : String(format);
    return String(client.callUrl(entry, formatName));
  }

  _ensureAudio() {
    if (this._audio) {
      return this._audio;
    }
    const audio = new Audio();
    audio.preload = "metadata";
    for (const [name, handler] of Object.entries(this._onAudio)) {
      audio.addEventListener(name, handler);
    }
    this._audio = audio;
    return audio;
  }

  _destroyAudio() {
    const audio = this._audio;
    if (!audio) {
      return;
    }
    for (const [name, handler] of Object.entries(this._onAudio)) {
      audio.removeEventListener(name, handler);
    }
    try {
      audio.pause();
      audio.removeAttribute("src");
      audio.load();
    } catch (_) {
      // ignore
    }
    this._audio = null;
    this._audioCallId = null;
  }

  _audioError() {
    const error = this._audio && this._audio.error;
    if (!error) {
      return "audio error";
    }
    const code = error.code != null ? ` (code ${error.code})` : "";
    return `${error.message || "audio error"}${code}`;
  }

  _emitAudio(kind, extra = {}) {
    const audio = this._audio;
    const duration =
      audio && Number.isFinite(audio.duration) ? audio.duration : null;
    const position =
      audio && Number.isFinite(audio.currentTime) ? audio.currentTime : 0;
    this._emit({
      type: "audio",
      kind,
      callId: this._audioCallId,
      position,
      duration,
      ...extra,
    });
  }

  _handlePlayPromise(audio, played) {
    if (!played || typeof played.catch !== "function") {
      return;
    }
    played.catch((error) => {
      if (this._audio !== audio) {
        return;
      }
      // Starting another call, pausing or stopping interrupts play(); that is
      // not an audio failure.
      if (error && (error.name === "AbortError" || /interrupted by a call to pause/i.test(String(error.message)))) {
        return;
      }
      this._emitAudio("error", {
        error: error && error.message ? error.message : String(error),
      });
    });
  }

  playAudio(callId, url) {
    if (url == null || url === "") {
      this._emit({
        type: "audio",
        kind: "error",
        callId: callId == null ? null : String(callId),
        position: 0,
        duration: null,
        error: "missing audio URL",
      });
      return;
    }
    const audio = this._ensureAudio();
    const previousCallId = this._audioCallId;
    if (previousCallId != null && previousCallId !== callId) {
      try {
        audio.pause();
      } catch (_) {
        // ignore
      }
      this._emit({
        type: "audio",
        kind: "stopped",
        callId: previousCallId,
        position: 0,
        duration: Number.isFinite(audio.duration) ? audio.duration : null,
      });
    }
    this._audioCallId = callId == null ? null : String(callId);
    try {
      audio.src = String(url);
      audio.currentTime = 0;
      this._handlePlayPromise(audio, audio.play());
    } catch (error) {
      this._emitAudio("error", {
        error: error && error.message ? error.message : String(error),
      });
    }
  }

  pauseAudio() {
    if (!this._audio) {
      return;
    }
    try {
      this._audio.pause();
    } catch (_) {
      // ignore
    }
  }

  seekAudio(seconds, play = true) {
    const audio = this._ensureAudio();
    let target = Number(seconds);
    if (!Number.isFinite(target) || target < 0) {
      target = 0;
    }
    if (Number.isFinite(audio.duration) && audio.duration > 0) {
      target = Math.min(target, audio.duration);
    }
    try {
      audio.currentTime = target;
    } catch (_) {
      // metadata may not be available yet
    }
    if (play !== false) {
      try {
        this._handlePlayPromise(audio, audio.play());
      } catch (error) {
        this._emitAudio("error", {
          error: error && error.message ? error.message : String(error),
        });
      }
    }
    this._emitAudio("seeking");
  }

  stopAudio() {
    this._stopAudio();
  }

  _stopAudio() {
    const audio = this._audio;
    if (!audio) {
      return;
    }
    const previousCallId = this._audioCallId;
    this._audioCallId = null;
    try {
      audio.pause();
      audio.removeAttribute("src");
      audio.load();
    } catch (_) {
      // ignore
    }
    if (previousCallId != null) {
      this._emit({
        type: "audio",
        kind: "stopped",
        callId: previousCallId,
        position: 0,
        duration: null,
      });
    }
  }
}

export function createTrunkBridge(options) {
  return new TrunkBridge(options);
}

if (typeof window !== "undefined") {
  const existing = window.trpBridge;
  if (!existing) {
    const bridge = createTrunkBridge(window.__trpBridgeOptions || {});
    window.trpBridge = bridge;
  }
}
