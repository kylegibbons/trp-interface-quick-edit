// Retakes the store screenshots in web/screenshots against the fixture
// recorder and the built interface. Build first:
//
//   dart run tool/build_interface.dart
//   node tool/capture_screenshots.mjs [output folder]
//
// The screenshots use only sanitized fixture data. CHROME sets the browser
// executable when needed.
import { spawn, spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { startTestRecorder } from "./test_recorder/server.mjs";

const __filename = fileURLToPath(import.meta.url);
const repoRoot = resolve(__filename, "..", "..");
const webRoot = join(repoRoot, "build", "web");
const outDir = resolve(
  process.argv[2] ?? join(repoRoot, "web", "screenshots"),
);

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

async function main() {
  if (!existsSync(join(webRoot, "index.html"))) {
    throw new Error(
      "build/web is missing. Run `dart run tool/build_interface.dart` first.",
    );
  }
  mkdirSync(outDir, { recursive: true });

  const recorder = await startTestRecorder({ webRoot });
  let chromeProcess = null;
  let cdp = null;
  const userDataDir = mkdtempSync(join(tmpdir(), "trp-quick-edit-shots-"));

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

    const activePort = await waitForFile(
      join(userDataDir, "DevToolsActivePort"),
      15000,
      "Chrome DevToolsActivePort",
    );
    const debugPort = Number(activePort.split(/\r?\n/)[0].trim());
    const targetWs = await openPageTarget(debugPort);
    cdp = new CdpConnection(await connectWebSocket(targetWs));
    await cdp.send("Page.enable");
    await cdp.send("Runtime.enable");
    await cdp.send("Network.enable");

    const origin = new URL(recorder.url).origin;
    let shotCounter = 0;

    async function setViewport(width, height, deviceScaleFactor = 1) {
      await cdp.send("Emulation.setDeviceMetricsOverride", {
        width,
        height,
        deviceScaleFactor,
        mobile: false,
      });
    }

    async function navigate(label, width, height, deviceScaleFactor = 1) {
      await setViewport(width, height, deviceScaleFactor);
      try {
        await cdp.evaluate("localStorage.clear()");
      } catch {
        // First load may still be on about:blank.
      }
      const search = `?screenshot=${++shotCounter}`;
      await cdp.send("Page.navigate", { url: `${origin}/${search}` });
      await cdp.waitFor(
        "app bridge and greeting",
        `window.location.search === ${JSON.stringify(search)} && window.trpBridge && window.trpBridge.connected === true && window.trpBridge.hello && document.readyState === "complete"`,
        45000,
      );
      await cdp.waitFor(
        "Flutter's first frame",
        `Boolean(document.querySelector("flutter-view, flt-glass-pane, flt-scene-host"))`,
        30000,
      );
      await sleep(500);
    }

    async function findNode(predicate, description, timeoutMs = 10000) {
      const deadline = Date.now() + timeoutMs;
      while (Date.now() < deadline) {
        try {
          const info = await cdp.evaluate(`(() => {
            const norm = (value) => String(value == null ? "" : value).replace(/\\s+/g, " ").trim();
            const match = (n) => (${predicate});
            const matches = [];
            for (const n of document.querySelectorAll("flt-semantics")) {
              if (!match(n)) continue;
              const r = n.getBoundingClientRect();
              if (!(r.width > 0 && r.height > 0)) continue;
              matches.push({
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
            return matches[0] ?? null;
          })()`);
          if (info) {
            return info;
          }
        } catch {
          // Semantics tree may still be appearing.
        }
        await sleep(80);
      }
      throw new Error(`Timed out waiting for ${description}`);
    }

    async function clickNode(predicate, description) {
      const info = await findNode(predicate, description);
      await cdp.send("Input.dispatchMouseEvent", {
        type: "mouseMoved",
        x: info.cx,
        y: info.cy,
      });
      await cdp.send("Input.dispatchMouseEvent", {
        type: "mousePressed",
        x: info.cx,
        y: info.cy,
        button: "left",
        clickCount: 1,
      });
      await cdp.send("Input.dispatchMouseEvent", {
        type: "mouseReleased",
        x: info.cx,
        y: info.cy,
        button: "left",
        clickCount: 1,
      });
      await sleep(200);
      return info;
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
      await sleep(300);
    }

    async function waitForText(text, timeoutMs = 10000) {
      await cdp.waitFor(
        `semantics text ${JSON.stringify(text)}`,
        `Array.from(document.querySelectorAll("flt-semantics, input, textarea")).some((n) => ((n.getAttribute("aria-label") || "") + " " + (n.textContent || "")).includes(${JSON.stringify(text)}))`,
        timeoutMs,
      );
    }

    async function capture(name) {
      await sleep(500);
      const { data } = await cdp.send("Page.captureScreenshot", {
        format: "png",
        fromSurface: true,
      });
      const buffer = Buffer.from(data, "base64");
      if (buffer.length > 2 * 1024 * 1024) {
        throw new Error(`${name} is larger than the store's 2 MB limit`);
      }
      writeFileSync(join(outDir, name), buffer);
      console.log(`Wrote ${join(outDir, name)} (${buffer.length} bytes)`);
    }

    const tabLabel = (label) =>
      `n.getAttribute("role") === "tab" && (norm(n.getAttribute("aria-label")) === ${JSON.stringify(label)} || norm(n.textContent) === ${JSON.stringify(label)})`;

    // Recent calls at desktop width.
    await navigate("recent", 1280, 800);
    await enableSemantics();
    await waitForText("Recent calls");
    await waitForText("Medic 13");
    await capture("main.png");

    // All Units at desktop width.
    await clickNode(tabLabel("All Units"), "All Units tab");
    await findNode(
      `n.getAttribute("role") === "button" && norm(n.textContent) === "ID"`,
      "All Units table header",
    );
    await waitForText("Medic 13");
    await capture("units.png");

    // Inline editor on a unit row.
    await clickNode(
      `n.getAttribute("role") === "button" && norm(n.textContent).includes("Medic 13")`,
      "Medic 13 unit row",
    );
    await cdp.waitFor(
      "unit name editor input",
      `Boolean(document.querySelector('input[data-semantics-role="text-field"]:not([aria-label="Search name, alias or unit ID"])'))`,
      5000,
    );
    await capture("editor.png");

    // Recent calls at phone width.
    await setViewport(412, 915, 2);
    await navigate("phone", 412, 915, 2);
    await enableSemantics();
    await waitForText("Recent calls");
    await waitForText("Medic 13");
    await capture("phone.png");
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
