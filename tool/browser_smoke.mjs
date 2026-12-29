import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { startTestRecorder } from "./test_recorder/server.mjs";

const __filename = fileURLToPath(import.meta.url);
const repoRoot = resolve(__filename, "..", "..");

function findChrome() {
  const candidates = [
    process.env.CHROME,
    process.env.CHROME_PATH,
    "google-chrome",
    "google-chrome-stable",
    "chromium",
    "chromium-browser",
  ].filter(Boolean);
  for (const candidate of candidates) {
    if (candidate.includes("/") && existsSync(candidate)) {
      return candidate;
    }
    const found = spawnSync("which", [candidate], { encoding: "utf8" });
    if (found.status === 0 && found.stdout.trim()) {
      return found.stdout.trim();
    }
  }
  throw new Error(
    `Chrome/Chromium not found. Set CHROME to the browser executable. Tried: ${candidates.join(", ")}`,
  );
}

function sleep(ms) {
  return new Promise((resolveSleep) => setTimeout(resolveSleep, ms));
}

async function waitForFile(path, timeoutMs, description) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (existsSync(path)) {
      const text = readFileSync(path, "utf8");
      if (text.trim()) {
        return text;
      }
    }
    await sleep(50);
  }
  throw new Error(`Timed out waiting for ${description}`);
}

class CdpConnection {
  constructor(socket) {
    this.socket = socket;
    this.nextId = 1;
    this.pending = new Map();
    this.handlers = new Map();
    this.closed = false;
    socket.addEventListener("message", (event) => {
      const raw =
        typeof event.data === "string"
          ? event.data
          : Buffer.from(event.data).toString("utf8");
      const message = JSON.parse(raw);
      if (message.id != null && this.pending.has(message.id)) {
        const pending = this.pending.get(message.id);
        this.pending.delete(message.id);
        if (message.error) {
          pending.reject(
            new Error(
              `CDP ${message.error.message}: ${JSON.stringify(message.error.data ?? "")}`,
            ),
          );
        } else {
          pending.resolve(message.result ?? {});
        }
        return;
      }
      if (message.method) {
        const listeners = this.handlers.get(message.method) ?? [];
        for (const listener of listeners) {
          listener(message.params ?? {});
        }
      }
    });
    socket.addEventListener("close", () => {
      this.closed = true;
      for (const pending of this.pending.values()) {
        pending.reject(new Error("CDP connection closed"));
      }
      this.pending.clear();
    });
  }

  send(method, params = {}) {
    if (this.closed) {
      return Promise.reject(new Error("CDP connection is closed"));
    }
    const id = this.nextId++;
    return new Promise((resolveSend, rejectSend) => {
      this.pending.set(id, { resolve: resolveSend, reject: rejectSend });
      this.socket.send(JSON.stringify({ id, method, params }));
    });
  }

  on(method, callback) {
    const listeners = this.handlers.get(method) ?? [];
    listeners.push(callback);
    this.handlers.set(method, listeners);
  }

  async evaluate(expression) {
    const result = await this.send("Runtime.evaluate", {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (result.exceptionDetails) {
      const details = result.exceptionDetails;
      const text =
        details.exception?.description ??
        details.text ??
        JSON.stringify(details);
      throw new Error(`Page evaluation failed: ${text}`);
    }
    return result.result?.value;
  }

  async waitFor(description, expression, timeoutMs = 30000) {
    const deadline = Date.now() + timeoutMs;
    let lastError = null;
    while (Date.now() < deadline) {
      try {
        const value = await this.evaluate(`Boolean(${expression})`);
        if (value === true) {
          return;
        }
      } catch (error) {
        lastError = error;
      }
      await sleep(100);
    }
    throw new Error(
      `Timed out waiting for ${description}${lastError ? `: ${lastError.message}` : ""}`,
    );
  }
}

async function openPageTarget(debugPort, timeoutMs = 15000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const response = await fetch(`http://127.0.0.1:${debugPort}/json/list`);
      if (response.ok) {
        const list = await response.json();
        const page = list.find(
          (item) => item.type === "page" && item.webSocketDebuggerUrl,
        );
        if (page) {
          return page.webSocketDebuggerUrl;
        }
      }
    } catch {
      // Chrome is still starting.
    }
    await sleep(100);
  }
  throw new Error("Timed out waiting for a Chrome page target");
}

async function connectWebSocket(url) {
  const socket = new WebSocket(url);
  await new Promise((resolveOpen, rejectOpen) => {
    const timer = setTimeout(
      () => rejectOpen(new Error("Timed out opening CDP WebSocket")),
      10000,
    );
    socket.addEventListener(
      "open",
      () => {
        clearTimeout(timer);
        resolveOpen();
      },
      { once: true },
    );
    socket.addEventListener(
      "error",
      (event) => {
        clearTimeout(timer);
        rejectOpen(new Error(`CDP WebSocket error: ${String(event)}`));
      },
      { once: true },
    );
  });
  return socket;
}

function assert(condition, message, details) {
  if (!condition) {
    const suffix =
      details === undefined ? "" : `\nDetails: ${JSON.stringify(details, null, 2)}`;
    throw new Error(`Smoke assertion failed: ${message}${suffix}`);
  }
}

async function main() {
  const webRoot = join(repoRoot, "build", "web");
  if (!existsSync(join(webRoot, "index.html"))) {
    throw new Error("build/web is missing. Run `dart run tool/build_interface.dart` first.");
  }
  const interfaceVersion = JSON.parse(
    readFileSync(join(webRoot, "interface.json"), "utf8"),
  ).version;

  const recorder = await startTestRecorder({ webRoot });
  let chromeProcess = null;
  let cdp = null;
  const userDataDir = mkdtempSync(join(tmpdir(), "trp-quick-edit-smoke-"));

  try {
    const chromePath = findChrome();
    const chromeArgs = [
      "--headless=new",
      "--no-sandbox",
      "--disable-gpu",
      "--disable-dev-shm-usage",
      "--remote-debugging-port=0",
      `--user-data-dir=${userDataDir}`,
      "--no-first-run",
      "--no-default-browser-check",
      "--disable-background-networking",
      "--disable-component-update",
      "--disable-sync",
      "--disable-default-apps",
      "--disable-domain-reliability",
      "--disable-client-side-phishing-detection",
      "--disable-breakpad",
      "--disable-crash-reporter",
      "--no-pings",
      "--disable-search-engine-choice-screen",
      "--disable-features=Translate,MediaRouter,OptimizationHints,AutofillServerCommunication,InterestFeedContentSuggestions,CalculateNativeWinOcclusion,CertificateTransparencyComponentUpdater",
      "--autoplay-policy=no-user-gesture-required",
      "--mute-audio",
      "about:blank",
    ];

    chromeProcess = spawn(chromePath, chromeArgs, {
      stdio: ["ignore", "pipe", "pipe"],
    });
    let chromeStderr = "";
    chromeProcess.stderr.on("data", (chunk) => {
      chromeStderr += chunk.toString();
      if (chromeStderr.length > 20000) {
        chromeStderr = chromeStderr.slice(-20000);
      }
    });
    chromeProcess.on("exit", (code, signal) => {
      if (code !== 0 && signal == null) {
        // Recorded for failure diagnostics below.
      }
    });

    const activePort = await waitForFile(
      join(userDataDir, "DevToolsActivePort"),
      15000,
      "Chrome DevToolsActivePort",
    );
    const debugPort = Number(activePort.split(/\r?\n/)[0].trim());
    const targetWs = await openPageTarget(debugPort);
    const socket = await connectWebSocket(targetWs);
    cdp = new CdpConnection(socket);

    const requests = [];
    const webSockets = [];
    const exceptions = [];
    const consoleErrors = [];
    const failedRequests = [];

    cdp.on("Network.requestWillBeSent", (params) => {
      requests.push({
        url: params.request?.url ?? "",
        method: params.request?.method ?? "GET",
        type: params.type ?? null,
        initiator: params.initiator?.type ?? null,
      });
    });
    cdp.on("Network.webSocketCreated", (params) => {
      webSockets.push(params.url);
    });
    cdp.on("Network.loadingFailed", (params) => {
      if (!params.canceled) {
        failedRequests.push({
          errorText: params.errorText,
          type: params.type ?? null,
          requestId: params.requestId,
        });
      }
    });
    cdp.on("Runtime.exceptionThrown", (params) => {
      exceptions.push(params.exceptionDetails);
    });
    cdp.on("Runtime.consoleAPICalled", (params) => {
      if (params.type === "error") {
        consoleErrors.push(
          (params.args ?? [])
            .map((arg) => arg.value ?? arg.description ?? "")
            .join(" "),
        );
      }
    });

    await cdp.send("Page.enable");
    await cdp.send("Runtime.enable");
    await cdp.send("Network.enable");
    await cdp.send("Log.enable");

    const origin = new URL(recorder.url).origin;

    const quote = (value) => JSON.stringify(value);
    const buttonLabel = (label) =>
      `n.getAttribute("role") === "button" && (norm(n.getAttribute("aria-label")) === ${quote(label)} || norm(n.textContent) === ${quote(label)})`;
    const tabLabel = (label) =>
      `n.getAttribute("role") === "tab" && (norm(n.getAttribute("aria-label")) === ${quote(label)} || norm(n.textContent) === ${quote(label)})`;

    const ui = (() => {
      let reloadCounter = 0;

      async function clickAt(x, y) {
        await cdp.send("Input.dispatchMouseEvent", {
          type: "mouseMoved",
          x,
          y,
        });
        await cdp.send("Input.dispatchMouseEvent", {
          type: "mousePressed",
          x,
          y,
          button: "left",
          clickCount: 1,
        });
        await cdp.send("Input.dispatchMouseEvent", {
          type: "mouseReleased",
          x,
          y,
          button: "left",
          clickCount: 1,
        });
      }

      async function dragAt(fromX, fromY, toX, toY, { steps = 10, settleMs = 180 } = {}) {
        await cdp.send("Input.dispatchMouseEvent", {
          type: "mouseMoved",
          x: fromX,
          y: fromY,
        });
        await cdp.send("Input.dispatchMouseEvent", {
          type: "mousePressed",
          x: fromX,
          y: fromY,
          button: "left",
          clickCount: 1,
        });
        await sleep(40);
        for (let step = 1; step <= steps; step += 1) {
          const t = step / steps;
          await cdp.send("Input.dispatchMouseEvent", {
            type: "mouseMoved",
            x: fromX + (toX - fromX) * t,
            y: fromY + (toY - fromY) * t,
            button: "left",
            buttons: 1,
          });
          await sleep(25);
        }
        await cdp.send("Input.dispatchMouseEvent", {
          type: "mouseReleased",
          x: toX,
          y: toY,
          button: "left",
          clickCount: 1,
        });
        await sleep(settleMs);
      }

      async function wheelAt(x, y, deltaY, { times = 1, settleMs = 180 } = {}) {
        for (let index = 0; index < times; index += 1) {
          await cdp.send("Input.dispatchMouseEvent", {
            type: "mouseWheel",
            x,
            y,
            deltaX: 0,
            deltaY,
          });
          await sleep(60);
        }
        await sleep(settleMs);
      }

      async function findNode(
        predicate,
        description,
        { timeoutMs = 10000, requireVisible = true } = {},
      ) {
        const deadline = Date.now() + timeoutMs;
        let lastError = null;
        while (Date.now() < deadline) {
          try {
            const info = await cdp.evaluate(`(() => {
              const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
              const nodes = Array.from(document.querySelectorAll("flt-semantics"));
              const match = (n) => { return (${predicate}); };
              const matches = [];
              for (const n of nodes) {
                if (!match(n)) continue;
                const r = n.getBoundingClientRect();
                if (!(r.width > 0 && r.height > 0)) continue;
                if (${requireVisible ? "true" : "false"} && (r.right <= 0 || r.bottom <= 0 || r.left >= window.innerWidth || r.top >= window.innerHeight)) continue;
                matches.push({
                  id: n.id,
                  role: n.getAttribute("role"),
                  aria: n.getAttribute("aria-label"),
                  text: (n.textContent || "").trim(),
                  x: r.x,
                  y: r.y,
                  width: r.width,
                  height: r.height,
                  cx: r.x + r.width / 2,
                  cy: r.y + r.height / 2,
                });
              }
              matches.sort((a, b) => a.width * a.height - b.width * b.height);
              return matches.length > 0 ? matches[0] : null;
            })()`);
            if (info) {
              return info;
            }
          } catch (error) {
            lastError = error;
          }
          await sleep(80);
        }
        throw new Error(
          `Timed out waiting for ${description}${lastError ? `: ${lastError.message}` : ""}`,
        );
      }

      async function clickNode(predicate, description, options = {}) {
        const info = await findNode(predicate, description, options);
        const x =
          options.fractionX == null
            ? info.cx
            : info.x + info.width * options.fractionX;
        const y = info.cy;
        await clickAt(x, y);
        await sleep(options.settleMs ?? 120);
        return info;
      }

      async function waitForText(text, timeoutMs = 10000) {
        const needle = quote(text);
        await cdp.waitFor(
          `semantics text ${needle}`,
          `Array.from(document.querySelectorAll("flt-semantics, input, textarea")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes(${needle}))`,
          timeoutMs,
        );
      }

      async function enableSemantics() {
        await cdp.evaluate(`(() => {
          const placeholder = document.querySelector("flt-semantics-placeholder");
          if (placeholder) {
            placeholder.focus();
            placeholder.click();
            return true;
          }
          return false;
        })()`);
        await cdp.send("Input.dispatchKeyEvent", {
          type: "keyDown",
          key: "Enter",
          code: "Enter",
          windowsVirtualKeyCode: 13,
          nativeVirtualKeyCode: 13,
        });
        await cdp.send("Input.dispatchKeyEvent", {
          type: "keyUp",
          key: "Enter",
          code: "Enter",
          windowsVirtualKeyCode: 13,
          nativeVirtualKeyCode: 13,
        });
        await cdp.waitFor(
          "Flutter semantics tree",
          `document.querySelectorAll('flt-semantics[role="tab"]').length >= 2`,
          10000,
        );
      }

      async function installAudioProbe() {
        await cdp.evaluate(`(() => {
          window.__smokeAudioEvents = [];
          if (window.trpBridge) {
            window.trpBridge.addEventListener((json) => {
              try {
                const event = JSON.parse(json);
                if (event.type === "audio") {
                  window.__smokeAudioEvents.push(event);
                }
              } catch (_) {}
            });
          }
          return true;
        })()`);
      }

      async function audioEvents() {
        return cdp.evaluate(`window.__smokeAudioEvents || []`);
      }

      async function waitForAudio(predicate, description, timeoutMs = 6000) {
        const deadline = Date.now() + timeoutMs;
        while (Date.now() < deadline) {
          const events = await audioEvents();
          if (events.some(predicate)) {
            return events;
          }
          await sleep(80);
        }
        throw new Error(
          `Timed out waiting for ${description}: ${JSON.stringify(await audioEvents())}`,
        );
      }

      async function reload({
        scenario = null,
        clearStorage = true,
        width = 1280,
        height = 1000,
      } = {}) {
        if (scenario) {
          recorder.setScenario(scenario);
        } else {
          recorder.resetScenario();
        }
        await cdp.send("Emulation.setDeviceMetricsOverride", {
          width,
          height,
          deviceScaleFactor: 1,
          mobile: false,
        });
        if (clearStorage) {
          try {
            await cdp.evaluate(`localStorage.clear()`);
          } catch {
            // First load may still be on about:blank.
          }
        }
        const search = `?smoke=${++reloadCounter}`;
        await cdp.send("Page.navigate", { url: `${origin}/${search}` });
        await cdp.waitFor(
          "reloaded app bridge and greeting",
          `window.location.search === ${quote(search)} && window.trpBridge && window.trpBridge.connected === true && window.trpBridge.hello && document.readyState === "complete"`,
          45000,
        );
        await cdp.waitFor(
          "reloaded Flutter frame",
          `Boolean(document.querySelector("flutter-view, flt-glass-pane, flt-scene-host"))`,
          30000,
        );
        await sleep(300);
        await enableSemantics();
        await waitForText("Connected");
        await installAudioProbe();
      }

      async function setInputText(
        selector,
        text,
        { timeoutMs = 8000 } = {},
      ) {
        await cdp.waitFor(
          `input ${selector}`,
          `Boolean(document.querySelector(${quote(selector)}))`,
          timeoutMs,
        );
        const focused = await cdp.evaluate(`(() => {
          const input = document.querySelector(${quote(selector)});
          if (!input) return false;
          input.focus();
          if (typeof input.select === "function") {
            input.select();
          }
          return true;
        })()`);
        if (!focused) {
          throw new Error(`Could not focus input ${selector}`);
        }
        await sleep(40);
        await cdp.send("Input.insertText", { text });
        await sleep(120);
      }

      async function inputValue(selector) {
        return cdp.evaluate(
          `(() => { const input = document.querySelector(${quote(selector)}); return input ? input.value : null; })()`,
        );
      }

      async function inputRect(selector) {
        return cdp.evaluate(`(() => {
          const input = document.querySelector(${quote(selector)});
          if (!input) return null;
          const r = input.getBoundingClientRect();
          return { x: r.x, y: r.y, width: r.width, height: r.height };
        })()`);
      }

      async function openAllUnits() {
        await clickNode(tabLabel("All Units"), "All Units tab");
        await findNode(
          'n.getAttribute("role") === "button" && norm(n.textContent) === "ID"',
          "All Units table header",
        );
      }

      async function openEditorForRow(rowIncludes) {
        await clickNode(
          `n.getAttribute("role") === "button" && norm(n.textContent).includes(${quote(rowIncludes)})`,
          `unit row containing ${rowIncludes}`,
        );
        await cdp.waitFor(
          "unit name editor input",
          `Boolean(document.querySelector('input[data-semantics-role="text-field"]:not([aria-label="Search name, alias or unit ID"])'))`,
          5000,
        );
        await sleep(120);
      }

      async function clickButton(label, description = `${label} button`, options = {}) {
        return clickNode(buttonLabel(label), description, options);
      }

      return {
        reload,
        findNode,
        clickNode,
        clickAt,
        dragAt,
        wheelAt,
        waitForText,
        audioEvents,
        waitForAudio,
        setInputText,
        inputValue,
        inputRect,
        openAllUnits,
        openEditorForRow,
        clickButton,
      };
    })();

    await cdp.send("Page.navigate", { url: `${origin}/` });
    await cdp.waitFor(
      "Flutter and the fixture recorder to connect",
      `window.trpBridge && window.trpBridge.connected === true && window.trpBridge.hello && document.readyState === "complete"`,
      45000,
    );
    await cdp.waitFor(
      "Flutter's first frame",
      `Boolean(document.querySelector("flutter-view, flt-glass-pane, flt-scene-host"))`,
      30000,
    );

    const results = await cdp.evaluate(`(async () => {
      const bridge = window.trpBridge;
      const fixture = window.__trunkFixture;
      const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
      const waitUntil = async (predicate, timeoutMs = 4000) => {
        const deadline = Date.now() + timeoutMs;
        while (Date.now() < deadline) {
          const value = predicate();
          if (value) return value;
          await sleep(15);
        }
        return null;
      };
      const events = [];
      bridge.addEventListener((json) => {
        try {
          events.push(JSON.parse(json));
        } catch (_) {}
      });
      const audioEvents = [];
      bridge.addEventListener((json) => {
        try {
          const event = JSON.parse(json);
          if (event.type === "audio") audioEvents.push(event);
        } catch (_) {}
      });

      const out = {};
      out.initial = {
        connected: bridge.connected,
        access: bridge.access,
        user: bridge.user,
        helloAccess: bridge.hello?.access ?? null,
        helloUser: bridge.hello?.user ?? null,
        helloHasUser: Object.prototype.hasOwnProperty.call(bridge.hello || {}, "user"),
        helloVersion: bridge.hello?.version ?? null,
        fixtureConnected: fixture?.connected ?? false,
        fixtureHelloCount: fixture?.helloCount ?? 0,
        talkgroupCount: fixture?.talkgroupRows?.test?.length ?? 0,
        serviceWorkerRegistrations: navigator.serviceWorker
          ? (await navigator.serviceWorker.getRegistrations()).length
          : 0,
      };

      const queryId = "smoke-query-1";
      bridge.callsQuery(queryId, JSON.stringify({ limit: 1 }));
      const callsResult = await waitUntil(() =>
        events.find(
          (event) =>
            event.type === "message" &&
            event.message?.type === "callsResult" &&
            String(event.message.id) === queryId,
        ),
      );
      out.callsResult = callsResult
        ? {
            id: callsResult.message.id,
            count: callsResult.message.entries?.length ?? 0,
            next: callsResult.message.next ?? null,
          }
        : null;

      bridge.radioQuery(
        "smoke-unit-detail",
        JSON.stringify({ what: "unit", system: "test", key: 7187 }),
      );
      const unitDetail = await waitUntil(() =>
        events.find(
          (event) =>
            event.type === "message" &&
            event.message?.type === "radioResult" &&
            String(event.message.id) === "smoke-unit-detail",
        ),
      );
      out.unitDetail = unitDetail
        ? {
            id: unitDetail.message.id,
            what: unitDetail.message.what,
            unit: unitDetail.message.unit ?? null,
            rowUnit: unitDetail.message.row?.unit ?? null,
            recentCount: unitDetail.message.recent?.length ?? 0,
            tgsCount: unitDetail.message.tgs?.length ?? 0,
            affiliationsCount: unitDetail.message.affiliations?.length ?? 0,
          }
        : null;

      bridge.callsQuery(
        "smoke-unit-calls-1",
        JSON.stringify({ system: "test", unit: 7187, limit: 1 }),
      );
      const unitCallsFirst = await waitUntil(() =>
        events.find(
          (event) =>
            event.type === "message" &&
            event.message?.type === "callsResult" &&
            String(event.message.id) === "smoke-unit-calls-1",
        ),
      );
      out.unitCallsFirst = unitCallsFirst
        ? {
            count: unitCallsFirst.message.entries?.length ?? 0,
            next: unitCallsFirst.message.next ?? null,
            paths: (unitCallsFirst.message.entries ?? []).map(
              (entry) => entry.path,
            ),
          }
        : null;
      if (out.unitCallsFirst?.next) {
        bridge.callsQuery(
          "smoke-unit-calls-2",
          JSON.stringify({
            system: "test",
            unit: 7187,
            limit: 1,
            cursor: out.unitCallsFirst.next,
          }),
        );
        const unitCallsSecond = await waitUntil(() =>
          events.find(
            (event) =>
              event.type === "message" &&
              event.message?.type === "callsResult" &&
              String(event.message.id) === "smoke-unit-calls-2",
          ),
        );
        out.unitCallsSecond = unitCallsSecond
          ? {
              count: unitCallsSecond.message.entries?.length ?? 0,
              next: unitCallsSecond.message.next ?? null,
              paths: (unitCallsSecond.message.entries ?? []).map(
                (entry) => entry.path,
              ),
            }
          : null;
      }

      bridge.setUnitName("test", 7187, "Medic 13");
      const edited = await waitUntil(() =>
        events.find(
          (event) =>
            event.type === "message" && event.message?.type === "unitNameEdited",
        ),
      );
      out.unitNameEdited = edited ? edited.message : null;
      out.sentSetUnitName = (fixture?.commands || []).some(
        (command) =>
          command.type === "setUnitName" &&
          command.system === "test" &&
          Number(command.unit) === 7187 &&
          command.name === "Medic 13",
      );

      const entry = {
        path: "test/2026/12/28/101-1798463735_851012500",
        audio: true,
      };
      out.callUrlWav = bridge.callUrl(JSON.stringify(entry), "wav");
      out.callUrlJson = bridge.callUrl(JSON.stringify(entry), "json");

      out.session = JSON.parse(await bridge.session());

      bridge.playAudio("smoke-call", out.callUrlWav);
      await waitUntil(
        () =>
          audioEvents.some((event) => event.kind === "loadedmetadata") &&
          audioEvents.some(
            (event) => event.kind === "play" || event.kind === "playing",
          ),
        5000,
      );
      bridge.pauseAudio();
      await waitUntil(() => audioEvents.some((event) => event.kind === "pause"), 2000);
      bridge.seekAudio(1.0, true);
      await waitUntil(
        () =>
          audioEvents.some((event) => event.kind === "seeking") ||
          audioEvents.some((event) => event.kind === "seeked"),
        2000,
      );

      const beforeSwitch = audioEvents.length;
      bridge.playAudio("smoke-call-2", out.callUrlWav);
      const switched = await waitUntil(() => {
        const recent = audioEvents.slice(beforeSwitch);
        return recent.some(
          (event) =>
            event.kind === "loadedmetadata" && event.callId === "smoke-call-2",
        ) && recent.some(
          (event) =>
            (event.kind === "play" || event.kind === "playing") &&
            event.callId === "smoke-call-2",
        );
      }, 5000);
      bridge.pauseAudio();
      await waitUntil(
        () =>
          audioEvents
            .slice(beforeSwitch)
            .some(
              (event) =>
                event.kind === "pause" && event.callId === "smoke-call-2",
            ),
        2000,
      );
      bridge.stopAudio();
      await sleep(50);
      const switchEvents = audioEvents.slice(beforeSwitch);
      out.switch = {
        switched: Boolean(switched),
        firstStopped: switchEvents.some(
          (event) => event.kind === "stopped" && event.callId === "smoke-call",
        ),
        secondLoaded: switchEvents.some(
          (event) =>
            event.kind === "loadedmetadata" && event.callId === "smoke-call-2",
        ),
        secondPlayed: switchEvents.some(
          (event) =>
            (event.kind === "play" || event.kind === "playing") &&
            event.callId === "smoke-call-2",
        ),
        secondPaused: switchEvents.some(
          (event) => event.kind === "pause" && event.callId === "smoke-call-2",
        ),
      };
      out.audio = {
        kinds: [...new Set(audioEvents.map((event) => event.kind))],
        duration:
          audioEvents.find((event) => event.kind === "loadedmetadata")?.duration ??
          null,
        errors: audioEvents
          .filter((event) => event.kind === "error")
          .map((event) => event.error),
      };

      const beforeKick = events.length;
      const kicked = fixture.kick();
      const reconnected = await waitUntil(() => {
        const recent = events.slice(beforeKick);
        const connections = recent
          .filter((event) => event.type === "connection")
          .map((event) => event.connected);
        const hello = recent.some(
          (event) =>
            event.type === "message" && event.message?.type === "hello",
        );
        const sawFalse = connections.includes(false);
        const lastTrue = connections.lastIndexOf(true);
        const firstFalse = connections.indexOf(false);
        return sawFalse && lastTrue > firstFalse && hello;
      }, 6000);
      out.reconnect = {
        kicked,
        reconnected: Boolean(reconnected),
        connections: events
          .slice(beforeKick)
          .filter((event) => event.type === "connection")
          .map((event) => event.connected),
        closed: events
          .slice(beforeKick)
          .filter((event) => event.type === "closed")
          .map((event) => event.reason),
        helloMessages: events
          .slice(beforeKick)
          .filter(
            (event) =>
              event.type === "message" && event.message?.type === "hello",
          ).length,
        connected: bridge.connected,
        access: bridge.access,
        helloVersion: bridge.hello?.version ?? null,
        fixtureHelloCount: fixture?.helloCount ?? 0,
      };
      return out;
    })()`);

    assert(results.initial.connected === true, "bridge did not report connected", results.initial);
    assert(results.initial.access === "control", "bridge access was not control", results.initial);
    assert(results.initial.helloAccess === "control", "hello access was not control", results.initial);
    assert(
      results.initial.helloHasUser && results.initial.helloUser === null,
      "hello did not expose a null user",
      results.initial,
    );
    assert(results.initial.helloVersion === "0.9.0", "hello version missing", results.initial);
    assert(results.initial.fixtureHelloCount >= 1, "fixture never sent a greeting", results.initial);
    assert(
      results.initial.serviceWorkerRegistrations === 0,
      "a service worker was registered",
      results.initial,
    );
    assert(
      results.callsResult &&
        results.callsResult.id === "smoke-query-1" &&
        results.callsResult.count >= 1 &&
        results.callsResult.next,
      "callsQuery did not return the fixture result",
      results.callsResult,
    );
    assert(
      results.initial.talkgroupCount === 2,
      "fixture greeting did not include talkgroups",
      results.initial,
    );
    assert(
      results.unitDetail &&
        results.unitDetail.what === "unit" &&
        Number(results.unitDetail.unit) === 7187 &&
        Number(results.unitDetail.rowUnit) === 7187 &&
        results.unitDetail.recentCount === 3 &&
        results.unitDetail.tgsCount === 2 &&
        results.unitDetail.affiliationsCount === 1,
      "unit detail fixture did not include recent, tgs and affiliations",
      results.unitDetail,
    );
    assert(
      results.unitCallsFirst &&
        results.unitCallsFirst.count === 1 &&
        results.unitCallsFirst.paths[0].includes("101-") &&
        results.unitCallsFirst.next &&
        results.unitCallsSecond &&
        results.unitCallsSecond.count === 1 &&
        results.unitCallsSecond.paths[0] !== results.unitCallsFirst.paths[0] &&
        results.unitCallsSecond.next === null,
      "callsQuery filtering by unit and cursor pagination did not page",
      { first: results.unitCallsFirst, second: results.unitCallsSecond },
    );
    assert(
      results.unitNameEdited &&
        results.unitNameEdited.name === "Medic 13" &&
        Number(results.unitNameEdited.unit) === 7187,
      "setUnitName was not acknowledged with unitNameEdited",
      results.unitNameEdited,
    );
    assert(results.sentSetUnitName === true, "fixture did not receive setUnitName");
    assert(
      typeof results.callUrlWav === "string" &&
        results.callUrlWav.startsWith(`${origin}/calls/`) &&
        results.callUrlWav.endsWith(
          "/test/2026/12/28/101-1798463735_851012500.wav",
        ),
      "callUrl did not resolve the wav URL on the same origin",
      results.callUrlWav,
    );
    assert(
      typeof results.callUrlJson === "string" &&
        results.callUrlJson.endsWith(
          "/test/2026/12/28/101-1798463735_851012500.json",
        ),
      "callUrl did not resolve the json URL",
      results.callUrlJson,
    );
    assert(
      results.session?.ok === true &&
        results.session.session?.auth === true &&
        results.session.session?.access === "control" &&
        results.session.session?.user === "operator",
      "session request did not return the fixture session",
      results.session,
    );
    assert(
      results.audio.kinds.includes("loadedmetadata") &&
        (results.audio.kinds.includes("play") ||
          results.audio.kinds.includes("playing")) &&
        results.audio.kinds.includes("pause") &&
        (results.audio.kinds.includes("seeking") ||
          results.audio.kinds.includes("seeked")),
      "audio element did not report load/play/pause/seek events",
      results.audio,
    );
    assert(
      typeof results.audio.duration === "number" &&
        Math.abs(results.audio.duration - 2) < 0.25,
      "audio duration was not read from the audio element",
      results.audio,
    );
    assert(results.audio.errors.length === 0, "audio element reported errors", results.audio);
    assert(
      results.switch.switched === true &&
        results.switch.firstStopped === true &&
        results.switch.secondLoaded === true &&
        results.switch.secondPlayed === true &&
        results.switch.secondPaused === true,
      "switching calls did not stop the first recording and play, pause the second",
      results.switch,
    );
    assert(
      results.reconnect.kicked === true &&
        results.reconnect.reconnected === true &&
        results.reconnect.connections.includes(false) &&
        results.reconnect.connections.includes(true) &&
        results.reconnect.closed.includes("lost") &&
        results.reconnect.helloMessages >= 1 &&
        results.reconnect.fixtureHelloCount >= 2 &&
        results.reconnect.connected === true &&
        results.reconnect.access === "control",
      "bridge did not report disconnect and reconnect across a fresh greeting",
      results.reconnect,
    );

    // --- Milestone 6: exercise the built Flutter UI through Chromium ---
    const editorInput =
      'input[data-semantics-role="text-field"]:not([aria-label="Search name, alias or unit ID"])';
    const searchInput = 'input[aria-label="Search name, alias or unit ID"]';
    const enabledPlayButton =
      'n.getAttribute("role") === "button" && (norm(n.getAttribute("aria-label")) === "Play" || norm(n.textContent) === "Play") && n.getAttribute("aria-disabled") !== "true"';

    // Playback: playable call, pause, seek, missing audio and switching calls.
    await ui.reload({ clearStorage: true });
    await ui.waitForText("TRP Quick Edit");
    await ui.waitForText(`v${interfaceVersion}`);
    const statusIconNode = await ui.findNode(
      'norm(n.textContent).includes("Connected") && !norm(n.textContent).includes("TRP Quick Edit")',
      "connected header status icon",
    );
    assert(
      statusIconNode.text.includes("Recorder 0.9.0") &&
        statusIconNode.text.includes("Connected"),
      "header status icon does not expose connected state and recorder version tooltip",
      statusIconNode,
    );
    await cdp.send("Input.dispatchMouseEvent", {
      type: "mouseMoved",
      x: statusIconNode.cx,
      y: statusIconNode.cy,
    });
    await sleep(700);
    await ui.waitForText("Recorder 0.9.0", 3000);
    const removedHeaderText = await cdp.evaluate(`Array.from(document.querySelectorAll("flt-semantics")).map((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).trim()).filter((text) => text === "Access: listen" || text === "Access: control" || text.startsWith("User:"))`);
    assert(
      removedHeaderText.length === 0,
      "header still shows access or user",
      removedHeaderText,
    );
    await ui.waitForText("Recording failed");
    await ui.waitForText("Recent calls");
    const recentTabs = await cdp.evaluate(`Array.from(document.querySelectorAll("flt-semantics")).filter((n) => n.getAttribute("role") === "tab").map((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).trim())`);
    assert(
      recentTabs.some((text) => text.includes("Recent calls")) &&
        !recentTabs.some((text) => text.includes("Live / Recent")),
      "tab was not renamed to Recent calls",
      recentTabs,
    );
    const removedRecentSections = await cdp.evaluate(`Array.from(document.querySelectorAll("flt-semantics")).map((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).trim()).filter((text) => text === "On the air" || text === "Dropped calls" || text.includes("No calls are being recorded") || text.startsWith("Dropped:"))`);
    assert(
      removedRecentSections.length === 0,
      "Recent calls still renders on-the-air or dropped-call sections",
      removedRecentSections,
    );
    const timelineLabels = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).map((n) => (n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).join(" ")`,
    );
    assert(
      timelineLabels.includes("Medic 13") && timelineLabels.includes("Engine 3"),
      "Recent calls timelines did not render unit block labels",
      { hasMedic: timelineLabels.includes("Medic 13"), hasEngine: timelineLabels.includes("Engine 3") },
    );
    const disabledPlays = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).filter((n) => n.getAttribute("role") === "button" && (n.textContent || "").trim() === "Play" && n.getAttribute("aria-disabled") === "true").length`,
    );
    assert(
      disabledPlays >= 1,
      "missing-audio call did not disable its play button",
      disabledPlays,
    );
    const firstPlayablePath = "test/2026/12/28/101-1798463736_851012500";
    const secondPlayablePath = "test/2026/12/28/101-1798463735_851012500";
    await ui.clickNode(enabledPlayButton, "enabled Play button");
    await ui.waitForAudio(
      (event) =>
        event.kind === "loadedmetadata" &&
        event.callId === firstPlayablePath,
      "loadedmetadata for the first playable call",
    );
    await ui.waitForAudio(
      (event) =>
        (event.kind === "play" || event.kind === "playing") &&
        event.callId === firstPlayablePath,
      "play for the first playable call",
    );
    await ui.waitForText("Pause");
    await ui.clickButton("Pause", "Pause button");
    await ui.waitForAudio(
      (event) => event.kind === "pause" && event.callId === firstPlayablePath,
      "pause for the first playable call",
    );
    await ui.clickNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "" && !n.getAttribute("aria-label") && n.getBoundingClientRect().width > 300 && n.getBoundingClientRect().height <= 40',
      "completed-call timeline axis",
      { fractionX: 0.1 },
    );
    await ui.waitForAudio(
      (event) =>
        (event.kind === "seeking" || event.kind === "seeked") &&
        event.callId === firstPlayablePath,
      "seek event for the first playable call",
    );
    // Resume the call if layering at the end paused it, then start the other
    // call while it plays.
    const playingButton = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => n.getAttribute("role") === "button" && (n.textContent || "").trim() === "Pause")`,
    );
    if (!playingButton) {
      await ui.clickNode(enabledPlayButton, "enabled Play button to resume");
      await ui.waitForText("Pause", 2000);
    }
    await ui.clickNode(enabledPlayButton, "second enabled Play button");
    await ui.waitForAudio(
      (event) =>
        event.kind === "stopped" && event.callId === firstPlayablePath,
      "stopping the first call before switching",
    );
    await ui.waitForAudio(
      (event) =>
        (event.kind === "play" || event.kind === "playing") &&
        event.callId === secondPlayablePath,
      "play for the second playable call",
    );
    await ui.clickButton("Pause", "Pause button for second call");
    await ui.waitForAudio(
      (event) =>
        event.kind === "pause" && event.callId === secondPlayablePath,
      "pause for the second playable call",
    );
    await sleep(200);
    const playbackAudio = await ui.audioEvents();
    assert(
      playbackAudio.every((event) => event.kind !== "error"),
      "UI playback reported an audio error",
      playbackAudio,
    );

    // Reconnect shown in the built UI.
    const helloBeforeKick = await cdp.evaluate(
      "window.__trunkFixture.helloCount",
    );
    await cdp.evaluate("window.__trunkFixture.kick(1200)");
    await ui.waitForText("Disconnected", 4000);
    await ui.waitForText("Connection lost", 4000);
    await ui.waitForText("Connected", 6000);
    const helloAfterKick = await cdp.evaluate(
      "window.__trunkFixture.helloCount",
    );
    assert(
      helloAfterKick > helloBeforeKick,
      "built UI did not reconnect through a fresh greeting",
      { helloBeforeKick, helloAfterKick },
    );

    // Recent calls keep the visible call in place when a new call arrives while
    // scrolled, and show the new call normally when already at the top.
    await ui.reload({
      clearStorage: true,
      height: 700,
      scenario: { historyExtra: 8 },
    });
    await ui.waitForText("Recent calls");
    const visibleArchivedAnchor = async () =>
      cdp.evaluate(`(() => {
        const candidates = [];
        for (const n of document.querySelectorAll("flt-semantics")) {
          const text = ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).replace(/\\s+/g, " ").trim();
          if (!/Archived \\d+/.test(text)) continue;
          const r = n.getBoundingClientRect();
          if (!(r.width > 0 && r.height > 0)) continue;
          if (r.bottom <= 120 || r.top >= window.innerHeight - 30) continue;
          candidates.push({ text, y: r.y, area: r.width * r.height });
        }
        candidates.sort((a, b) => a.area - b.area);
        return candidates[0] || null;
      })()`);
    let scrollAnchor = null;
    for (let attempt = 0; attempt < 8 && !scrollAnchor; attempt += 1) {
      await ui.wheelAt(640, 440, 260);
      scrollAnchor = await visibleArchivedAnchor();
    }
    assert(
      scrollAnchor,
      "could not scroll Recent calls to an archived call",
      scrollAnchor,
    );
    const prependedPath = "test/2026/12/28/901-1798470000_851000000";
    await cdp.evaluate(
      `window.__trunkFixture.pushConcludedCall({ path: ${quote(prependedPath)}, tag: "Live prepend", startMs: 1798470000000 })`,
    );
    await cdp.waitFor(
      "fixture to record the prepended call",
      `window.__trunkFixture.history[0]?.path === ${quote(prependedPath)}`,
      4000,
    );
    await sleep(600);
    const prependVisibleEarly = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Live prepend"))`,
    );
    assert(
      !prependVisibleEarly,
      "new concluded call was added before pressing Load calls",
    );
    const anchorAfter = await cdp.evaluate(`(() => {
      const candidates = [];
      for (const n of document.querySelectorAll("flt-semantics")) {
        const text = ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).replace(/\\s+/g, " ").trim();
        if (text !== ${quote(scrollAnchor.text)}) continue;
        const r = n.getBoundingClientRect();
        if (!(r.width > 0 && r.height > 0)) continue;
        candidates.push({ y: r.y, area: r.width * r.height });
      }
      candidates.sort((a, b) => a.area - b.area);
      return candidates[0] || null;
    })()`);
    assert(
      anchorAfter && Math.abs(anchorAfter.y - scrollAnchor.y) <= 2,
      "scrolled Recent calls moved while a new call was pending",
      { before: scrollAnchor, after: anchorAfter },
    );
    await ui.waitForText("Load 1 Call", 5000);
    await ui.clickNode(
      `norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Load 1 Call")`,
      "Load calls button in the Recent calls header",
    );
    await ui.waitForText("Live prepend", 6000);
    const prependNode = await ui.findNode(
      'norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Live prepend")',
      "new call at the top after loading while scrolled",
      { requireVisible: true },
    );
    assert(
      prependNode.y < 520,
      "Load calls did not scroll the list to the top",
      { prependNode, scrollAnchor },
    );
    await cdp.waitFor(
      "new badge on the loaded call",
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        const text = norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || ""));
        return text.includes("Live prepend") && text.includes("New");
      })`,
      4000,
    );
    await sleep(600);
    const prependStillNew = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        const text = norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || ""));
        return text.includes("Live prepend") && text.includes("New");
      })`,
    );
    assert(
      prependStillNew,
      "New highlight did not persist until the next Load calls press",
    );

    await ui.reload({ clearStorage: true, height: 700 });
    await ui.waitForText("Recent calls");
    const opsBefore = await ui.findNode(
      'n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System Ops test")',
      "Ops call at the top of Recent calls",
    );
    const topPath = "test/2026/12/28/902-1798470660_851000000";
    await cdp.evaluate(
      `window.__trunkFixture.pushConcludedCall({ path: ${quote(topPath)}, tag: "Live top", startMs: 1798470660000 })`,
    );
    await ui.waitForText("Load 1 Call", 5000);
    const liveTopEarly = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Live top"))`,
    );
    assert(
      !liveTopEarly,
      "new call appeared before Load calls at the top of Recent calls",
    );
    await ui.clickNode(
      `norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Load 1 Call")`,
      "Load calls button in the header at the top",
    );
    await ui.waitForText("Live top", 5000);
    const topNode = await ui.findNode(
      'norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Live top")',
      "new call title at the top of Recent calls",
    );
    const opsAfter = await ui.findNode(
      'n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System Ops test")',
      "Ops call after the new call was loaded",
    );
    assert(
      opsAfter.y >= opsBefore.y + 20 && topNode.y < opsAfter.y,
      "new call did not appear at the top when Recent calls was at the top",
      { opsBefore, opsAfter, topNode },
    );

    const secondTopPath = "test/2026/12/28/903-1798470720_851000000";
    await cdp.evaluate(
      `window.__trunkFixture.pushConcludedCall({ path: ${quote(secondTopPath)}, tag: "Live second", startMs: 1798470720000 })`,
    );
    await ui.waitForText("Load 1 Call", 5000);
    await ui.clickNode(
      `norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Load 1 Call")`,
      "Load calls button for the second top call",
    );
    await ui.waitForText("Live second", 5000);
    const highlightCards = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).filter((n) => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        const text = norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || ""));
        return text.includes("Live second") && text.includes("New");
      })`,
    );
    const oldHighlight = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        const text = norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || ""));
        return text.includes("Live top") && text.includes("New");
      })`,
    );
    assert(
      highlightCards.length > 0 && !oldHighlight,
      "next Load calls press did not replace the previous New highlight",
      { highlightCards, oldHighlight },
    );

    // Short system name tooltip, call metadata, timeline labels/TGIDs,
    // space-to-pause, avoided talkgroup count/picker/dialog and persisted
    // avoidance.
    await ui.reload({ clearStorage: true, height: 1000 });
    await ui.waitForText("Recent calls");
    const systemNode = await ui.findNode(
      'n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System Ops test") && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Length 0:04")',
      "short system name and full-name tooltip on the Ops call",
    );
    assert(
      String(systemNode.aria || "").includes("Test System") &&
        String(systemNode.aria || "").includes("test") &&
        String(systemNode.aria || "").includes("Started "),
      "call did not expose the short system name, full-name tooltip, length and start time",
      systemNode,
    );
    const timelineText = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).map((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || ""))).join(" ")`,
    );
    assert(
      timelineText.includes("0:04") &&
        timelineText.includes("Length 0:04") &&
        timelineText.includes("Medic 13 (0x1C13)") &&
        timelineText.includes("Engine 3 (1795)"),
      "timeline end time or unit TGID labels were not shown",
      timelineText,
    );
    await ui.clickNode(enabledPlayButton, "enabled Play button for shortcuts");
    await ui.waitForAudio(
      (event) =>
        (event.kind === "play" || event.kind === "playing") &&
        event.callId === firstPlayablePath,
      "play before space shortcut",
    );
    await ui.waitForText("0:00", 3000);
    await cdp.send("Input.dispatchKeyEvent", {
      type: "keyDown",
      key: " ",
      code: "Space",
      windowsVirtualKeyCode: 32,
      nativeVirtualKeyCode: 32,
    });
    await cdp.send("Input.dispatchKeyEvent", {
      type: "keyUp",
      key: " ",
      code: "Space",
      windowsVirtualKeyCode: 32,
      nativeVirtualKeyCode: 32,
    });
    await ui.waitForAudio(
      (event) => event.kind === "pause" && event.callId === firstPlayablePath,
      "pause from space key",
    );
    const eventsAfterPause = (await ui.audioEvents()).length;
    await cdp.send("Input.dispatchKeyEvent", {
      type: "keyDown",
      key: " ",
      code: "Space",
      windowsVirtualKeyCode: 32,
      nativeVirtualKeyCode: 32,
    });
    await cdp.send("Input.dispatchKeyEvent", {
      type: "keyUp",
      key: " ",
      code: "Space",
      windowsVirtualKeyCode: 32,
      nativeVirtualKeyCode: 32,
    });
    await sleep(300);
    const eventsAfterSecondSpace = await ui.audioEvents();
    assert(
      eventsAfterSecondSpace
        .slice(eventsAfterPause)
        .every((event) => event.kind !== "play" && event.kind !== "playing"),
      "space resumed audio while paused",
      eventsAfterSecondSpace.slice(eventsAfterPause),
    );

    const avoidInputSelector = 'input[aria-label*="Avoid talkgroup"]';
    const avoidFieldWidth = () =>
      cdp.evaluate(`(() => {
        const input = document.querySelector(${quote(avoidInputSelector)});
        const node = input && input.closest("flt-semantics");
        return node ? node.getBoundingClientRect().width : null;
      })()`);
    const avoidRect = await ui.inputRect(avoidInputSelector);
    assert(avoidRect, "searchable avoid talkgroup input was not rendered");
    const initialAvoidFieldWidth = await avoidFieldWidth();
    assert(
      initialAvoidFieldWidth >= 200 &&
        initialAvoidFieldWidth <= 1280 - 24,
      "avoid talkgroup field width was not at least 200 px",
      initialAvoidFieldWidth,
    );
    await ui.setInputText(avoidInputSelector, "fire");
    await sleep(300);
    await ui.waitForText("Fire Dispatch · test", 3000);
    const fireOption = await ui.findNode(
      `n.getAttribute("role") === "button" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Fire Dispatch · test")`,
      "Fire Dispatch option in avoid picker",
    );
    assert(
      Math.abs(fireOption.width - initialAvoidFieldWidth) <= 1.5,
      "avoid dropdown options did not match the field width",
      { fieldWidth: initialAvoidFieldWidth, optionWidth: fireOption.width },
    );
    const filteredOutOps = await cdp.evaluate(
      `!Array.from(document.querySelectorAll("flt-semantics")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Ops · test"))`,
    );
    assert(filteredOutOps, "avoid talkgroup dropdown did not filter its list");
    await ui.clickNode(
      `norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Fire Dispatch · test")`,
      "Fire Dispatch option in avoid picker",
    );
    await cdp.waitFor(
      "Dispatch calls removed after avoiding",
      `(() => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        return !Array.from(document.querySelectorAll("flt-semantics")).some((n) => n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System Dispatch"));
      })()`,
      5000,
    );
    await ui.waitForText("Avoided: 1", 3000);
    const avoidedAfterFire = await cdp.evaluate(
      `JSON.parse(localStorage.getItem("trp-quick-edit.avoided-talkgroups") || "null")`,
    );
    assert(
      avoidedAfterFire &&
        avoidedAfterFire.version === 1 &&
        avoidedAfterFire.talkgroups.some(
          (entry) => entry.systemId === 7 && entry.talkgroupId === 101,
        ),
      "avoiding Fire Dispatch did not persist to browser storage",
      avoidedAfterFire,
    );

    const avoidRectAfterFire = await ui.inputRect(avoidInputSelector);
    const fieldWidthAfterFire = await avoidFieldWidth();
    assert(
      Math.abs(avoidRectAfterFire.width - avoidRect.width) <= 1 &&
        Math.abs(fieldWidthAfterFire - initialAvoidFieldWidth) <= 1,
      "avoid talkgroup field width changed after filtering and avoiding",
      {
        before: avoidRect.width,
        after: avoidRectAfterFire.width,
        fieldBefore: initialAvoidFieldWidth,
        fieldAfter: fieldWidthAfterFire,
      },
    );
    await cdp.send("Input.dispatchMouseEvent", {
      type: "mousePressed",
      x: avoidRectAfterFire.x + avoidRectAfterFire.width / 2,
      y: avoidRectAfterFire.y + avoidRectAfterFire.height / 2,
      button: "left",
      clickCount: 1,
    });
    await cdp.send("Input.dispatchMouseEvent", {
      type: "mouseReleased",
      x: avoidRectAfterFire.x + avoidRectAfterFire.width / 2,
      y: avoidRectAfterFire.y + avoidRectAfterFire.height / 2,
      button: "left",
      clickCount: 1,
    });
    await ui.waitForText("Ops · test", 3000);
    const opsOption = await ui.findNode(
      `n.getAttribute("role") === "button" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Ops · test")`,
      "Ops option after reopening the avoid picker",
    );
    assert(
      Math.abs(opsOption.width - initialAvoidFieldWidth) <= 1.5,
      "avoid dropdown width changed after avoiding an option",
      { fieldWidth: initialAvoidFieldWidth, optionWidth: opsOption.width },
    );
    const avoidedOptionStillShown = await cdp.evaluate(`(() => {
      const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
      return Array.from(document.querySelectorAll("flt-semantics")).some((n) => n.getAttribute("role") === "button" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Fire Dispatch · test"));
    })()`);
    assert(
      !avoidedOptionStillShown,
      "avoided talkgroup still appeared in the dropdown",
    );
    await cdp.send("Input.dispatchKeyEvent", {
      type: "keyDown",
      key: "Escape",
      code: "Escape",
      windowsVirtualKeyCode: 27,
      nativeVirtualKeyCode: 27,
    });
    await cdp.send("Input.dispatchKeyEvent", {
      type: "keyUp",
      key: "Escape",
      code: "Escape",
      windowsVirtualKeyCode: 27,
      nativeVirtualKeyCode: 27,
    });
    await sleep(200);

    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Avoid Ops")`,
      "avoid talkgroup button on the Ops call",
    );
    await cdp.waitFor(
      "Ops call removed after avoiding",
      `(() => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        return !Array.from(document.querySelectorAll("flt-semantics")).some((n) => n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System Ops"));
      })()`,
      5000,
    );
    const avoidedAfterBoth = await cdp.evaluate(
      `JSON.parse(localStorage.getItem("trp-quick-edit.avoided-talkgroups") || "null")`,
    );
    assert(
      avoidedAfterBoth &&
        avoidedAfterBoth.talkgroups.some(
          (entry) => entry.systemId === 7 && entry.talkgroupId === 101,
        ) &&
        avoidedAfterBoth.talkgroups.some(
          (entry) => entry.systemId === 7 && entry.talkgroupId === 102,
        ),
      "avoiding both talkgroups did not persist",
      avoidedAfterBoth,
    );

    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.getAttribute("aria-label") || n.textContent).includes("Avoided: 2")`,
      "Avoided talkgroups count button",
    );
    await ui.waitForText("Avoided talkgroups", 3000);
    await ui.waitForText("Fire Dispatch · test", 3000);
    await ui.waitForText("Ops · test", 3000);
    const allowButtonCount = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).filter((n) => n.getAttribute("role") === "button" && ((n.textContent || "").trim() === "Allow")).length`,
    );
    assert(
      allowButtonCount === 2,
      "avoided talkgroups dialog did not list one Allow button per row",
      allowButtonCount,
    );
    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Allow"`,
      "Allow button for Fire Dispatch",
    );
    await cdp.waitFor(
      "avoided talkgroup list to drop the allowed row",
      `(() => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        const dialog = document.querySelector('flt-semantics[role="alertdialog"]');
        if (!dialog) return false;
        const text = norm(Array.from(dialog.querySelectorAll("flt-semantics")).map((n) => (n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).join(" "));
        return !text.includes("Fire Dispatch") && text.includes("Ops · test");
      })()`,
      4000,
    );
    const avoidedAfterRemoval = await cdp.evaluate(
      `JSON.parse(localStorage.getItem("trp-quick-edit.avoided-talkgroups") || "null")`,
    );
    assert(
      avoidedAfterRemoval &&
        avoidedAfterRemoval.talkgroups.length === 1 &&
        avoidedAfterRemoval.talkgroups.every(
          (entry) => entry.systemId === 7 && entry.talkgroupId === 102,
        ),
      "allowing an avoided talkgroup did not persist removal",
      avoidedAfterRemoval,
    );
    const dialogAfterAllow = await cdp.evaluate(`(() => {
      const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
      const dialog = document.querySelector('flt-semantics[role="alertdialog"]');
      const text = dialog
        ? norm(Array.from(dialog.querySelectorAll("flt-semantics")).map((n) => (n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).join(" "))
        : "";
      return { open: Boolean(dialog), hasFire: text.includes("Fire Dispatch"), hasOps: text.includes("Ops · test") };
    })()`);
    assert(
      dialogAfterAllow.open &&
        !dialogAfterAllow.hasFire &&
        dialogAfterAllow.hasOps,
      "allowing one avoided talkgroup did not keep the dialog open with the remaining row",
      dialogAfterAllow,
    );

    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Clear all"`,
      "Clear all avoided talkgroups button",
    );
    await ui.waitForText("Clear all avoided talkgroups?", 3000);
    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Cancel"`,
      "Cancel clear all avoided talkgroups",
    );
    await cdp.waitFor(
      "avoid dialog to stay open after cancelling Clear all",
      `(() => {
        const dialogs = Array.from(document.querySelectorAll('flt-semantics[role="alertdialog"]'));
        if (dialogs.length !== 1) return false;
        const text = dialogs[0].textContent || "";
        const stored = JSON.parse(localStorage.getItem("trp-quick-edit.avoided-talkgroups") || "null");
        return text.includes("Avoided talkgroups") && !text.includes("Clear all avoided talkgroups?") && stored && stored.talkgroups.length === 1;
      })()`,
      4000,
    );
    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Close"`,
      "Close avoided talkgroups dialog",
    );
    await cdp.waitFor(
      "avoided talkgroups dialog to close",
      `!document.querySelector('flt-semantics[role="alertdialog"]')`,
      4000,
    );

    await ui.reload({ clearStorage: false, height: 1000 });
    await ui.waitForText("Recent calls");
    await ui.waitForText("Avoided: 1", 5000);
    const remainingPersistedGroups = await cdp.evaluate(
      `(() => {
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        const groups = Array.from(document.querySelectorAll("flt-semantics")).filter((n) => n.getAttribute("role") === "group").map((n) => norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")));
        return {
          ops: groups.filter((text) => text.includes("Test System Ops")).length,
          dispatch: groups.filter((text) => text.includes("Test System Dispatch")).length,
        };
      })()`,
    );
    assert(
      remainingPersistedGroups.ops === 0 &&
        remainingPersistedGroups.dispatch >= 1,
      "allowed talkgroup did not return while avoided talkgroup stayed hidden after reload",
      remainingPersistedGroups,
    );

    // Extended fixture scenario: analog talkgroup name, metadata, heading
    // layout, details dialog, timeline snapping, TGID labels, hide-named and
    // clear calls.
    await ui.reload({
      clearStorage: true,
      height: 1200,
      scenario: { extendedHistory: true },
    });
    await ui.waitForText("Recent calls");
    await ui.waitForText("Analog Fire", 5000);
    const analogPath = "conv/2026/12/28/201-1798465000_154325000";
    const analogStart = new Date(1798465000000);
    const analogStartLabel = `Started ${String(analogStart.getHours()).padStart(2, "0")}:${String(analogStart.getMinutes()).padStart(2, "0")}`;
    await ui.waitForText("Length 0:04", 5000);
    await ui.waitForText(analogStartLabel, 5000);
    await ui.waitForText("Medic 13 (0x1C13)", 5000);
    await ui.waitForText("Engine 3 (1795)", 5000);
    await ui.waitForText("Alpha 657 (657)", 5000);
    const analogCard = await ui.findNode(
      `n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Analog Fire") && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Length 0:04")`,
      "analog call card with catalogue talkgroup name",
    );
    const analogCardText = String(analogCard.aria || "");
    assert(
      analogCardText.includes("Analog Fire") &&
        analogCardText.includes("conv") &&
        analogCardText.includes("Conventional") &&
        analogCardText.includes("Length 0:04") &&
        analogCardText.includes(analogStartLabel) &&
        !analogCardText.includes("Talkgroup 154325"),
      "analog call did not resolve its catalogue talkgroup, system, length and start labels",
      analogCard,
    );

    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).trim() === "Call details"`,
      "analog call details button",
    );
    await cdp.waitFor(
      "call details dialog",
      `Boolean(document.querySelector('flt-semantics[role="alertdialog"]'))`,
      4000,
    );
    const detailsText = await cdp.evaluate(
      `(() => {
        const dialog = document.querySelector('flt-semantics[role="alertdialog"]');
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        return dialog ? norm(dialog.textContent) : "";
      })()`,
    );
    for (const expected of [
      "Call details",
      "Analog Fire (154325)",
      "conv (Conventional) · ID 9",
      "Started",
      "Length",
      "0:04",
      "Call ID",
      "4",
      "Transmission ID",
      "test-conv-657-1798465000000",
      "Frequency",
      "154.325 MHz (154325000 Hz)",
      "Emergency",
      "Recording",
      "Available",
      "Path",
      analogPath,
      "Source units",
      "Alpha 657 (657), OTA 7187 (0x1C13)",
    ]) {
      assert(
        detailsText.includes(expected),
        `call details dialog missing ${JSON.stringify(expected)}`,
        detailsText,
      );
    }
    assert(
      !detailsText.includes("Encrypted"),
      "call details dialog showed an encrypted pill for an unencrypted call",
      detailsText,
    );
    await ui.clickButton("Close", "close call details dialog");
    await cdp.waitFor(
      "call details dialog to close",
      `!document.querySelector('flt-semantics[role="alertdialog"]')`,
      4000,
    );

    const analogAxis = await ui.findNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "" && !n.getAttribute("aria-label") && n.getBoundingClientRect().width > 300 && n.getBoundingClientRect().height <= 40`,
      "analog timeline axis",
    );
    await cdp.evaluate(`(() => {
      window.__smokeSeekTargets = [];
      const bridge = window.trpBridge;
      if (!bridge.__smokeOrigSeekAudio) {
        bridge.__smokeOrigSeekAudio = bridge.seekAudio;
        bridge.seekAudio = (seconds, play) => {
          window.__smokeSeekTargets.push(Number(seconds));
          return bridge.__smokeOrigSeekAudio(seconds, play);
        };
      }
      window.__smokeSemanticsPointerEvents = [];
      document.querySelectorAll("flt-semantics-host, flt-semantics").forEach((node) => {
        window.__smokeSemanticsPointerEvents.push([node, node.style.pointerEvents]);
        node.style.pointerEvents = "none";
      });
      return true;
    })()`);
    await ui.clickAt(
      analogAxis.x + analogAxis.width * 0.375 + 5,
      analogAxis.cy,
    );
    await cdp.waitFor(
      "tap near a transmission tick snapping to 1.5 seconds",
      `(window.__smokeSeekTargets || []).some((seconds) => Math.abs(seconds - 1.5) < 0.02)`,
      4000,
    );
    await ui.clickAt(analogAxis.x + analogAxis.width * 0.2, analogAxis.cy);
    await cdp.waitFor(
      "tap away from ticks keeping the pointer time",
      `(window.__smokeSeekTargets || []).some((seconds) => Math.abs(seconds - 0.8) < 0.02)`,
      4000,
    );
    const seekTargets = await cdp.evaluate("window.__smokeSeekTargets || []");
    await cdp.evaluate(`(() => {
      for (const [node, value] of window.__smokeSemanticsPointerEvents || []) {
        node.style.pointerEvents = value;
      }
      window.__smokeSemanticsPointerEvents = [];
      return true;
    })()`);
    assert(
      seekTargets.some((seconds) => Math.abs(seconds - 1.5) < 0.02) &&
        seekTargets.some((seconds) => Math.abs(seconds - 0.8) < 0.02),
      "timeline snap did not seek to the snapped transmission start",
      seekTargets,
    );

    await ui.clickNode(
      `n.getAttribute("aria-label") === "Hide named calls"`,
      "Hide named calls filter",
    );
    await ui.waitForText("2 hidden", 3000);
    const hiddenState = await cdp.evaluate(`(() => {
      const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
      const groups = Array.from(document.querySelectorAll("flt-semantics")).filter((n) => n.getAttribute("role") === "group").map((n) => norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")));
      const chip = document.querySelector('flt-semantics[aria-label="Hide named calls"]');
      return {
        checked: chip ? chip.getAttribute("aria-checked") : null,
        dispatch: groups.filter((text) => text.includes("Test System Dispatch")).length,
        analog: groups.filter((text) => text.includes("Analog Fire") && text.includes("Length 0:04")).length,
        ops: groups.filter((text) => text.includes("Test System Ops")).length,
      };
    })()`);
    assert(
      hiddenState.checked === "true" &&
        hiddenState.dispatch === 0 &&
        hiddenState.analog === 1 &&
        hiddenState.ops === 1,
      "Hide named calls did not hide only the explicitly named calls",
      hiddenState,
    );

    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Clear calls"`,
      "Clear calls button with filtered calls",
    );
    await ui.waitForText("Clear calls?", 3000);
    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Cancel"`,
      "Cancel clear calls",
    );
    await cdp.waitFor(
      "Clear calls dialog to close with calls intact after cancel",
      `(() => {
        if (document.querySelector('flt-semantics[role="alertdialog"]')) return false;
        const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
        return Array.from(document.querySelectorAll("flt-semantics")).some((n) => n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Analog Fire"));
      })()`,
      4000,
    );
    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Clear calls"`,
      "Clear calls button for confirmation",
    );
    await ui.waitForText("Clear calls?", 3000);
    await ui.clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "Clear calls"`,
      "Confirm Clear calls",
    );
    await ui.waitForText("No completed calls yet.", 4000);
    const afterClear = await cdp.evaluate(`(() => {
      const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
      const chip = document.querySelector('flt-semantics[aria-label="Hide named calls"]');
      const clear = Array.from(document.querySelectorAll("flt-semantics")).find((n) => n.getAttribute("role") === "button" && norm(n.textContent) === "Clear calls");
      return {
        checked: chip ? chip.getAttribute("aria-checked") : null,
        hasAnalog: Array.from(document.querySelectorAll("flt-semantics")).some((n) => (n.textContent || "").includes("Analog Fire")),
        clearDisabled: clear ? clear.getAttribute("aria-disabled") : null,
      };
    })()`);
    assert(
      afterClear.checked === "true" &&
        !afterClear.hasAnalog &&
        afterClear.clearDisabled === "true",
      "Clear calls did not clear the list or keep session filter state",
      afterClear,
    );

    await ui.reload({
      clearStorage: true,
      width: 390,
      height: 900,
      scenario: { extendedHistory: true },
    });
    await ui.waitForText("Recent calls");
    await ui.waitForText("Analog Fire", 5000);
    const phoneAnalogCard = await ui.findNode(
      `n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Analog Fire") && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Length 0:04")`,
      "phone-width analog call card",
    );
    assert(
      phoneAnalogCard.height > analogCard.height &&
        phoneAnalogCard.width <= 390,
      "phone layout did not use the stacked heading while wide used one line",
      { wide: analogCard, phone: phoneAnalogCard },
    );

    // Save with success.
    await ui.reload({ clearStorage: true });
    await ui.openAllUnits();
    await ui.waitForText("Medic 13");
    await ui.openEditorForRow("Medic 13");
    await ui.waitForText("If cleared: OTA 7187 (OTA)");
    await ui.waitForText("OTA alias: OTA 7187");
    await ui.setInputText(editorInput, "Medic 14");
    await ui.clickButton("Save");
    await cdp.waitFor(
      "inline editor to close after success",
      `!document.querySelector(${quote(editorInput)})`,
      6000,
    );
    await ui.waitForText("Medic 14");
    const successCommands = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "setUnitName")`,
    );
    assert(
      successCommands.length === 1 &&
        successCommands[0].unit === 7187 &&
        successCommands[0].name === "Medic 14",
      "successful save did not send exactly one setUnitName",
      successCommands,
    );

    // Save with a protocol error keeps the draft open for retry or cancel.
    await ui.reload({ clearStorage: true });
    await ui.openAllUnits();
    await ui.openEditorForRow("Medic 13");
    await cdp.evaluate(
      `window.__trunkFixture.setUnitNameMode("error", { errorMessage: "Unit name rejected by recorder" })`,
    );
    await ui.setInputText(editorInput, "Error Draft");
    await ui.clickButton("Save");
    await ui.waitForText("Save failed", 5000);
    await ui.waitForText("Unit name rejected by recorder", 5000);
    await ui.clickButton("OK", "error dialog OK");
    await sleep(400);
    await cdp.waitFor(
      "error editor to remain open",
      `Boolean(document.querySelector(${quote(editorInput)}))`,
      3000,
    );
    await ui.waitForText("Retry", 2000);
    await cdp.evaluate(
      `window.__trunkFixture.setUnitNameMode("success")`,
    );
    // Activate Retry through its semantics node: the error text clears on
    // pointer down, which shifts the row before the pointer is released.
    await cdp.evaluate(`(() => {
      const retry = Array.from(document.querySelectorAll("flt-semantics")).find((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).trim() === "Retry");
      if (!retry) throw new Error("Retry button not found");
      retry.click();
    })()`);
    await cdp.waitFor(
      "error editor to close after retry",
      `!document.querySelector(${quote(editorInput)})`,
      6000,
    );
    await ui.waitForText("Error Draft");
    const errorCommands = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "setUnitName")`,
    );
    assert(
      errorCommands.length === 2 &&
        errorCommands.every(
          (command) => command.unit === 7187 && command.name === "Error Draft",
        ),
      "error retry did not resend the preserved draft",
      errorCommands,
    );

    // Save timeout after five seconds keeps the draft.
    await ui.reload({ clearStorage: true });
    await ui.openAllUnits();
    await ui.openEditorForRow("Medic 13");
    await cdp.evaluate(`window.__trunkFixture.setUnitNameMode("timeout")`);
    await ui.setInputText(editorInput, "Timeout Draft");
    await ui.clickButton("Save");
    await ui.waitForText("Save failed", 8000);
    await ui.waitForText("Timed out saving unit name", 2000);
    await ui.clickButton("OK", "timeout dialog OK");
    await cdp.waitFor(
      "timed-out editor to remain open",
      `Boolean(document.querySelector(${quote(editorInput)}))`,
      3000,
    );
    await ui.waitForText("Retry", 2000);
    await cdp.evaluate(
      `window.__trunkFixture.setUnitNameMode("success")`,
    );
    await ui.clickButton("Retry", "timeout Retry button");
    await cdp.waitFor(
      "timed-out editor to close after retry",
      `!document.querySelector(${quote(editorInput)})`,
      6000,
    );
    await ui.waitForText("Timeout Draft");
    const timeoutCommands = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "setUnitName")`,
    );
    assert(
      timeoutCommands.length === 2 &&
        timeoutCommands.every(
          (command) =>
            command.unit === 7187 && command.name === "Timeout Draft",
        ),
      "timeout retry did not resend the preserved draft",
      timeoutCommands,
    );

    // Disconnect during save fails it, keeps the draft and does not resend.
    await ui.reload({ clearStorage: true });
    await ui.openAllUnits();
    await ui.openEditorForRow("Medic 13");
    await cdp.evaluate(
      `window.__trunkFixture.setUnitNameMode("disconnect", { reconnectDelayMs: 2400 })`,
    );
    await ui.setInputText(editorInput, "Drop Draft");
    await ui.clickButton("Save");
    await ui.waitForText("Save failed", 5000);
    await ui.waitForText("Disconnected from the recorder", 2000);
    await ui.clickButton("OK", "disconnect dialog OK");
    await ui.waitForText("Connection lost", 2000);
    await cdp.waitFor(
      "editor open after disconnect",
      `Boolean(document.querySelector(${quote(editorInput)}))`,
      3000,
    );
    await ui.waitForText("Connected", 6000);
    const disconnectCommands = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "setUnitName")`,
    );
    assert(
      disconnectCommands.length === 1,
      "draft was resent automatically after reconnect",
      disconnectCommands,
    );
    await cdp.evaluate(
      `window.__trunkFixture.setUnitNameMode("success")`,
    );
    await sleep(500);
    await ui.waitForText("Retry", 2000);
    await ui.clickButton("Retry", "disconnect Retry button");
    await cdp.waitFor(
      "disconnected editor to close after retry",
      `!document.querySelector(${quote(editorInput)})`,
      6000,
    );
    await ui.waitForText("Drop Draft");
    const disconnectRetryCommands = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "setUnitName")`,
    );
    assert(
      disconnectRetryCommands.length === 2 &&
        disconnectRetryCommands.every(
          (command) => command.unit === 7187 && command.name === "Drop Draft",
        ),
      "disconnect retry did not resend the preserved draft",
      disconnectRetryCommands,
    );

    // Load older via the callsQuery cursor.
    await ui.reload({
      clearStorage: true,
      height: 1200,
      scenario: {
        historyNext: "cursor-older-1",
        callsQueryOlder: true,
      },
    });
    await ui.clickButton("Load older", "Load older button");
    await ui.waitForText("Archived Query", 6000);
    await ui.waitForText("No older calls.", 4000);
    const olderQueries = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "callsQuery")`,
    );
    assert(
      olderQueries.length === 1 &&
        olderQueries[0].cursor === "cursor-older-1" &&
        olderQueries[0].limit === 100,
      "Load older did not send the expected cursor query",
      olderQueries,
    );

    // Reload with stored preferences (search, sort and HEX).
    await ui.reload({ clearStorage: true });
    await ui.openAllUnits();
    await ui.clickButton("HEX", "HEX toggle");
    await ui.waitForText("0x703");
    await ui.clickButton("Name", "Name sort header");
    await ui.clickButton("Name", "Name sort header");
    await ui.setInputText(searchInput, "e");
    await cdp.waitFor(
      "All Units preferences written to localStorage",
      `(() => {
        try {
          const stored = JSON.parse(localStorage.getItem("trp-quick-edit.all-units") || "{}");
          return stored.version === 1 && stored.idFormat === "hex" && stored.searchText === "e" && stored.sortColumn === "name" && stored.sortDirection === "desc";
        } catch (_) {
          return false;
        }
      })()`,
      5000,
    );
    await ui.waitForText("0x1C13");
    await ui.waitForText("0x703");
    await ui.reload({ clearStorage: false });
    await ui.openAllUnits();
    await ui.waitForText("0x1C13");
    await ui.waitForText("0x703");
    const orderedRows = await cdp.evaluate(`Array.from(document.querySelectorAll("flt-semantics")).filter((n) => n.getAttribute("role") === "group" && n.getBoundingClientRect().width > 1000).map((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).replace(/\\s+/g, " ").trim()).filter((text) => text.includes("Test System") && text.includes("explicit"))`);
    assert(
      orderedRows.length === 2 &&
        orderedRows[0].includes("Medic 13") &&
        orderedRows[0].includes("0x1C13") &&
        orderedRows[1].includes("Engine 3") &&
        orderedRows[1].includes("0x703"),
      "stored search, sort and HEX preference were not applied after reload",
      orderedRows,
    );

    // Expanded unit details: talkgroups, recent calls, playback and pagination.
    await ui.reload({
      clearStorage: true,
      height: 1200,
      scenario: { historyExtra: 5 },
    });
    await ui.openAllUnits();
    await ui.waitForText("Medic 13");
    const unitRowButton = (name) =>
      `n.getAttribute("role") === "group" && n.getBoundingClientRect().width > 1000 && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes(${quote(name)}) && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System")`;
    await ui.clickNode(unitRowButton("Medic 13"), "Medic 13 unit row", {
      fractionX: 0.5,
    });
    await ui.waitForText("Talkgroups seen on", 6000);
    await ui.waitForText("Last talkgroup: Fire Dispatch", 6000);
    await ui.waitForText("Fire Dispatch · 3", 6000);
    await ui.waitForText("Ops · 1", 6000);
    const detailRadioQueries = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "radioQuery" && command.what === "unit" && Number(command.key) === 7187)`,
    );
    assert(
      detailRadioQueries.length >= 1 &&
        detailRadioQueries[0].system === "test",
      "expanded unit details did not query the unit detail",
      detailRadioQueries,
    );
    const firstUnitCallPath = "test/2026/12/28/101-1798463736_851012500";
    await ui.clickButton("Play", "expanded call Play button");
    await ui.waitForAudio(
      (event) =>
        event.kind === "loadedmetadata" &&
        event.callId === firstUnitCallPath,
      "expanded unit call loadedmetadata",
    );
    await ui.waitForAudio(
      (event) =>
        (event.kind === "play" || event.kind === "playing") &&
        event.callId === firstUnitCallPath,
      "expanded unit call play",
    );
    await ui.clickButton("Pause", "expanded call Pause button");
    await ui.waitForAudio(
      (event) =>
        event.kind === "pause" && event.callId === firstUnitCallPath,
      "expanded unit call pause",
    );
    await ui.clickNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "" && !n.getAttribute("aria-label") && n.getBoundingClientRect().width > 300 && n.getBoundingClientRect().height <= 40',
      "expanded call timeline axis",
      { fractionX: 0.2 },
    );
    await ui.waitForAudio(
      (event) =>
        (event.kind === "seeking" || event.kind === "seeked") &&
        event.callId === firstUnitCallPath,
      "expanded unit call seek",
    );
    let loadMoreNode = null;
    for (let attempt = 0; attempt < 8 && !loadMoreNode; attempt += 1) {
      try {
        loadMoreNode = await ui.findNode(
          buttonLabel("Load more"),
          "expanded unit Load more button",
          { timeoutMs: 500 },
        );
      } catch {
        await ui.wheelAt(640, 600, 260);
      }
    }
    assert(
      loadMoreNode,
      "expanded unit details did not expose Load more",
      loadMoreNode,
    );
    await ui.clickButton("Load more", "expanded unit Load more button");
    await cdp.waitFor(
      "expanded unit Load more query",
      `window.__trunkFixture.commands.filter((command) => command.type === "callsQuery" && Number(command.unit) === 7187 && command.cursor).length >= 1`,
      5000,
    );
    await ui.wheelAt(640, 600, 320, { times: 2 });
    await ui.waitForText("Archived 5", 5000);
    const unitCallsCommands = await cdp.evaluate(
      `window.__trunkFixture.commands.filter((command) => command.type === "callsQuery" && Number(command.unit) === 7187)`,
    );
    assert(
      unitCallsCommands.length >= 2 &&
        unitCallsCommands[0].system === "test" &&
        unitCallsCommands[0].limit === 5 &&
        !unitCallsCommands[0].cursor &&
        unitCallsCommands[1].system === "test" &&
        unitCallsCommands[1].limit === 5 &&
        String(unitCallsCommands[1].cursor || "").startsWith("unit-page:"),
      "expanded unit call history did not paginate with the stored cursor",
      unitCallsCommands,
    );
    await ui.wheelAt(640, 440, -600, { times: 6 });
    await ui.clickNode(unitRowButton("Engine 3"), "Engine 3 unit row", {
      fractionX: 0.5,
    });
    await ui.waitForText("Fire Dispatch · 2", 6000);
    const remainingMedicDetails = await cdp.evaluate(
      `Array.from(document.querySelectorAll("flt-semantics")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Ops · 1"))`,
    );
    assert(
      remainingMedicDetails === false,
      "opening another unit detail did not collapse the first one",
    );
    await ui.clickNode(unitRowButton("Engine 3"), "Engine 3 unit row again", {
      fractionX: 0.5,
    });
    await cdp.waitFor(
      "expanded details to collapse",
      `!Array.from(document.querySelectorAll("flt-semantics")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Talkgroups seen on"))`,
      5000,
    );

    // Column resize and reorder are persisted across reload.
    await ui.reload({ clearStorage: true, height: 900 });
    await ui.openAllUnits();
    await ui.waitForText("Medic 13");
    const idHeader = await ui.findNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "ID"',
      "ID header",
    );
    const nameHeader = await ui.findNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "Name"',
      "Name header",
    );
    assert(
      idHeader.x < nameHeader.x,
      "All Units columns did not start in default order",
      { idHeader, nameHeader },
    );
    const resizeX = idHeader.x + idHeader.width + 23;
    await ui.dragAt(resizeX, idHeader.y + idHeader.height / 2, resizeX + 50, idHeader.y + idHeader.height / 2);
    await cdp.waitFor(
      "column width persisted after resize",
      `(() => {
        try {
          const stored = JSON.parse(localStorage.getItem("trp-quick-edit.all-units") || "{}");
          return stored.version === 1 && Number(stored.widths?.id) >= 120;
        } catch (_) {
          return false;
        }
      })()`,
      5000,
    );
    const idAfterResize = await ui.findNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "ID"',
      "ID header after resize",
    );
    const nameAfterResize = await ui.findNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "Name"',
      "Name header after resize",
    );
    const nameDragX = nameAfterResize.x + nameAfterResize.width + 10;
    await ui.dragAt(
      nameDragX,
      nameAfterResize.y + nameAfterResize.height / 2,
      idAfterResize.x + 12,
      nameAfterResize.y + nameAfterResize.height / 2,
    );
    await cdp.waitFor(
      "column order persisted after reorder",
      `(() => {
        try {
          const stored = JSON.parse(localStorage.getItem("trp-quick-edit.all-units") || "{}");
          return stored.version === 1 && stored.columns?.[0] === "name" && stored.columns?.[1] === "id" && Number(stored.widths?.id) >= 120;
        } catch (_) {
          return false;
        }
      })()`,
      5000,
    );
    await ui.reload({ clearStorage: false, height: 900 });
    await ui.openAllUnits();
    await ui.waitForText("Medic 13");
    const nameHeaderReloaded = await ui.findNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "Name"',
      "reloaded Name header",
    );
    const idHeaderReloaded = await ui.findNode(
      'n.getAttribute("role") === "button" && norm(n.textContent) === "ID"',
      "reloaded ID header",
    );
    assert(
      nameHeaderReloaded.x < idHeaderReloaded.x &&
        idHeaderReloaded.width > idHeader.width + 30,
      "reloaded All Units columns did not keep reordered and resized settings",
      {
        initialIdWidth: idHeader.width,
        nameHeaderReloaded,
        idHeaderReloaded,
      },
    );

    // Phone layout: table scrolls horizontally and editing opens a sheet that
    // pauses playing audio and resumes it on close.
    await ui.reload({ clearStorage: true, width: 390, height: 844 });
    await ui.waitForText("Recent calls");
    await ui.clickNode(
      enabledPlayButton,
      "phone-width Recent calls Play button",
    );
    await ui.waitForAudio(
      (event) =>
        (event.kind === "play" || event.kind === "playing") &&
        event.callId === firstPlayablePath,
      "play before phone edit sheet",
    );
    await ui.openAllUnits();
    await ui.waitForText("Engine 3");
    await ui.clickNode(
      'n.getAttribute("role") === "button" && norm(n.textContent).includes("Medic 13")',
      "phone-width unit row",
    );
    await cdp.waitFor(
      "phone editor sheet input",
      `Boolean(document.querySelector(${quote(editorInput)}))`,
      5000,
    );
    await ui.waitForAudio(
      (event) => event.kind === "pause" && event.callId === firstPlayablePath,
      "pause while phone editor sheet is open",
    );
    const sheetRect = await ui.inputRect(editorInput);
    assert(
      sheetRect &&
        sheetRect.width > 300 &&
        sheetRect.x >= -1 &&
        sheetRect.x + sheetRect.width <= 391,
      "phone editor sheet does not fit the viewport width",
      sheetRect,
    );
    const beforeSheetClose = (await ui.audioEvents()).length;
    await ui.clickButton("Cancel", "phone sheet Cancel button");
    await cdp.waitFor(
      "phone editor sheet to close",
      `!document.querySelector(${quote(editorInput)})`,
      5000,
    );
    await cdp.waitFor(
      "audio resume after phone editor sheet closed",
      `window.__smokeAudioEvents.slice(${beforeSheetClose}).some((event) => (event.kind === "seeking" || event.kind === "seeked" || event.kind === "play" || event.kind === "playing") && event.callId === ${quote(firstPlayablePath)})`,
      5000,
    );

    // Read-only access disables editing and offers the /signin link.
    await ui.reload({
      clearStorage: true,
      scenario: {
        sessionFixture: "session-auth-on-listen-signed-in.json",
        helloAccess: "listen",
        helloUser: "operator",
      },
    });
    await ui.waitForText("Current access: listen", 5000);
    const accessHeaderText = await cdp.evaluate(`Array.from(document.querySelectorAll("flt-semantics")).map((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).trim()).filter((text) => text === "Access: listen" || text.startsWith("User:"))`);
    assert(
      accessHeaderText.length === 0,
      "read-only header still shows access or user",
      accessHeaderText,
    );
    await ui.waitForText("signed in as operator", 3000);
    await ui.waitForText("this interface is listen-only", 3000);
    await ui.waitForText("/signin", 3000);
    await ui.openAllUnits();
    await ui.waitForText("Medic 13");
    await ui.clickNode(
      'n.getAttribute("role") === "group" && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Medic 13") && norm((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes("Test System")',
      "read-only unit row",
      { requireVisible: true },
    );
    await sleep(300);
    assert(
      (await cdp.evaluate(
        `Boolean(document.querySelector(${quote(editorInput)}))`,
      )) === false,
      "editing was enabled without control access",
    );
    await ui.clickButton("/signin", "sign-in link");
    await cdp.waitFor(
      "navigation to /signin",
      `window.location.pathname === "/signin"`,
      5000,
    );
    await sleep(300);
    console.log("Browser UI validation passed.");

    const httpRequests = requests.filter(
      (request) =>
        request.url.startsWith("http://") || request.url.startsWith("https://"),
    );
    const crossOrigin = httpRequests.filter((request) => {
      try {
        return new URL(request.url).origin !== origin;
      } catch {
        return true;
      }
    });
    const crossOriginWs = webSockets.filter((url) => {
      try {
        const parsed = new URL(url);
        return `${parsed.protocol}//${parsed.host}` !== origin;
      } catch {
        return true;
      }
    });
    assert(
      crossOrigin.length === 0,
      `page made cross-origin requests: ${crossOrigin
        .map((request) => request.url)
        .join(", ")}`,
    );
    assert(
      crossOriginWs.length === 0,
      `page opened cross-origin WebSockets: ${crossOriginWs.join(", ")}`,
    );

    const urls = httpRequests.map((request) => request.url);
    const hasPath = (suffix) =>
      urls.some((url) => {
        try {
          return new URL(url).pathname === suffix;
        } catch {
          return false;
        }
      });
    const hasPathPart = (part) =>
      urls.some((url) => {
        try {
          return new URL(url).pathname.includes(part);
        } catch {
          return false;
        }
      });

    assert(hasPath("/bridge.js"), "built page did not load bridge.js", urls);
    assert(hasPath("/api/client.js"), "built page did not load fixture client.js", urls);
    assert(hasPath("/flutter_bootstrap.js"), "built page did not load flutter_bootstrap.js", urls);
    assert(hasPath("/main.dart.js"), "built page did not load main.dart.js", urls);
    assert(
      !urls.some((url) => url.includes("flutter_service_worker.js")),
      "built page requested a service worker",
      urls,
    );
    assert(
      hasPathPart("/canvaskit/"),
      "built page did not load local CanvasKit assets",
      urls,
    );
    assert(
      hasPathPart("/assets/"),
      "built page did not load local Flutter assets/fonts",
      urls,
    );

    assert(
      exceptions.length === 0,
      `uncaught page exceptions: ${exceptions
        .map((item) => item.exception?.description ?? item.text ?? "exception")
        .join("; ")}`,
      exceptions,
    );
    assert(
      consoleErrors.length === 0,
      `console errors: ${consoleErrors.join("; ")}`,
      consoleErrors,
    );
    assert(
      failedRequests.length === 0,
      `failed network requests: ${failedRequests
        .map((item) => `${item.errorText} (${item.type})`)
        .join("; ")}`,
      failedRequests,
    );

    console.log("Browser smoke test passed.");
    console.log(
      JSON.stringify(
        {
          origin,
          requests: httpRequests.length,
          canvasKitRequests: urls.filter((url) => url.includes("/canvaskit/")).length,
          greeting: results.initial.helloVersion,
          audioKinds: results.audio.kinds,
          reconnect: results.reconnect.connections,
        },
        null,
        2,
      ),
    );
  } catch (error) {
    console.error(error?.stack ?? String(error));
    process.exitCode = 1;
  } finally {
    try {
      cdp?.socket?.close();
    } catch {
      // ignore
    }
    if (chromeProcess && chromeProcess.exitCode == null) {
      chromeProcess.kill("SIGKILL");
    }
    await recorder.close();
    try {
      rmSync(userDataDir, { recursive: true, force: true });
    } catch {
      // ignore
    }
  }
}

await main();
