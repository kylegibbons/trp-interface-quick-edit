import { createServer } from "node:http";
import { createReadStream, existsSync, readFileSync, statSync } from "node:fs";
import { extname, join, normalize, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = resolve(__filename, "..");
const repoRoot = resolve(__dirname, "..", "..");

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".ttf": "font/ttf",
  ".otf": "font/otf",
  ".woff": "font/woff",
  ".woff2": "font/woff2",
  ".map": "application/json; charset=utf-8",
  ".txt": "text/plain; charset=utf-8",
  ".bin": "application/octet-stream",
  ".wav": "audio/wav",
};

function safeChild(parent, relativePath) {
  const parentResolved = resolve(parent);
  const candidate = resolve(parentResolved, `.${sep}${normalize(relativePath)}`);
  if (candidate !== parentResolved && !candidate.startsWith(`${parentResolved}${sep}`)) {
    return null;
  }
  return candidate;
}

function silentWav(seconds = 2, sampleRate = 8000) {
  const sampleCount = Math.floor(seconds * sampleRate);
  const dataSize = sampleCount;
  const buffer = Buffer.alloc(44 + dataSize);
  buffer.write("RIFF", 0, "ascii");
  buffer.writeUInt32LE(36 + dataSize, 4);
  buffer.write("WAVE", 8, "ascii");
  buffer.write("fmt ", 12, "ascii");
  buffer.writeUInt32LE(16, 16);
  buffer.writeUInt16LE(1, 20);
  buffer.writeUInt16LE(1, 22);
  buffer.writeUInt32LE(sampleRate, 24);
  buffer.writeUInt32LE(sampleRate, 28);
  buffer.writeUInt16LE(1, 32);
  buffer.writeUInt16LE(8, 34);
  buffer.write("data", 36, "ascii");
  buffer.writeUInt32LE(dataSize, 40);
  buffer.fill(128, 44);
  return buffer;
}

const DEFAULT_SCENARIO = {
  sessionFixture: "session-auth-on-builtin-signed-in.json",
  helloAccess: null,
  helloUser: null,
  unitNameMode: "success",
  unitNameDelayMs: 10,
  errorMessage: "Unit name rejected by recorder",
  reconnectDelayMs: 1500,
  historyExtra: 0,
  historyNext: null,
  callsQueryOlder: false,
  extendedHistory: false,
};

export function startTestRecorder({
  webRoot = join(repoRoot, "build", "web"),
  fixturesRoot = join(repoRoot, "test", "fixtures"),
  host = "127.0.0.1",
  port = 0,
  scenario = {},
} = {}) {
  const clientSource = readFileSync(join(__dirname, "fixture_client.js"));
  let state = { ...DEFAULT_SCENARIO, ...scenario };
  const wav = silentWav(2);

  const server = createServer((request, response) => {
    try {
      const requestUrl = new URL(request.url ?? "/", `http://${host}`);
      let pathname;
      try {
        pathname = decodeURIComponent(requestUrl.pathname);
      } catch {
        response.writeHead(400, { "Content-Type": "text/plain" });
        response.end("bad path");
        return;
      }

      if (pathname === "/api/client.js") {
        response.writeHead(200, {
          "Content-Type": "text/javascript; charset=utf-8",
          "Cache-Control": "no-store",
        });
        response.end(clientSource);
        return;
      }

      if (pathname === "/api/session") {
        const sessionFile = safeChild(
          fixturesRoot,
          state.sessionFixture ?? DEFAULT_SCENARIO.sessionFixture,
        );
        if (!sessionFile || !existsSync(sessionFile)) {
          response.writeHead(500, { "Content-Type": "text/plain" });
          response.end("session fixture missing");
          return;
        }
        response.writeHead(200, {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "no-store",
        });
        response.end(readFileSync(sessionFile));
        return;
      }

      if (pathname === "/fixtures/__scenario__.json") {
        response.writeHead(200, {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "no-store",
        });
        response.end(JSON.stringify(state));
        return;
      }

      if (pathname === "/api/ws") {
        response.writeHead(426, { "Content-Type": "text/plain" });
        response.end("WebSocket not used by fixture TrunkClient");
        return;
      }

      if (pathname.startsWith("/fixtures/")) {
        const relative = pathname.slice("/fixtures/".length);
        const file = safeChild(fixturesRoot, relative);
        if (!file || !existsSync(file) || !statSync(file).isFile()) {
          response.writeHead(404, { "Content-Type": "text/plain" });
          response.end("fixture not found");
          return;
        }
        response.writeHead(200, {
          "Content-Type": "application/json; charset=utf-8",
          "Cache-Control": "no-store",
        });
        response.end(readFileSync(file));
        return;
      }

      if (pathname.startsWith("/calls/")) {
        // The fixture's JSON-only call (102-…) has no audio and answers 404.
        if (pathname.includes("102-1798464335_851037500")) {
          response.writeHead(404, { "Content-Type": "text/plain" });
          response.end("not found");
          return;
        }
        // Serve a same-origin, playable recording for the other fixture calls.
        const range = request.headers.range;
        if (range) {
          const match = /^bytes=(\d*)-(\d*)$/.exec(range);
          if (!match) {
            response.writeHead(416, {
              "Content-Range": `bytes */${wav.length}`,
              "Content-Type": "audio/wav",
            });
            response.end();
            return;
          }
          const start = match[1] === "" ? 0 : Number(match[1]);
          const end =
            match[2] === "" ? wav.length - 1 : Math.min(Number(match[2]), wav.length - 1);
          if (Number.isNaN(start) || Number.isNaN(end) || start > end || start >= wav.length) {
            response.writeHead(416, {
              "Content-Range": `bytes */${wav.length}`,
              "Content-Type": "audio/wav",
            });
            response.end();
            return;
          }
          const chunk = wav.subarray(start, end + 1);
          response.writeHead(206, {
            "Content-Type": "audio/wav",
            "Content-Length": chunk.length,
            "Accept-Ranges": "bytes",
            "Content-Range": `bytes ${start}-${end}/${wav.length}`,
            "Cache-Control": "no-store",
          });
          response.end(chunk);
          return;
        }
        response.writeHead(200, {
          "Content-Type": "audio/wav",
          "Content-Length": wav.length,
          "Accept-Ranges": "bytes",
          "Cache-Control": "no-store",
        });
        response.end(wav);
        return;
      }

      let relative = pathname === "/" ? "/index.html" : pathname;
      if (relative.startsWith("/")) {
        relative = relative.slice(1);
      }
      let file = safeChild(webRoot, relative);
      if (file && existsSync(file) && statSync(file).isDirectory()) {
        file = join(file, "index.html");
      }
      if ((!file || !existsSync(file)) && !extname(pathname)) {
        file = join(webRoot, "index.html");
      }
      if (!file || !existsSync(file) || !statSync(file).isFile()) {
        response.writeHead(404, { "Content-Type": "text/plain" });
        response.end("not found");
        return;
      }
      const type = MIME_TYPES[extname(file).toLowerCase()] ?? "application/octet-stream";
      response.writeHead(200, {
        "Content-Type": type,
        "Cache-Control": "no-store",
      });
      createReadStream(file).pipe(response);
    } catch (error) {
      response.writeHead(500, { "Content-Type": "text/plain" });
      response.end(`test recorder error: ${String(error)}`);
    }
  });

  return new Promise((resolveStart, rejectStart) => {
    server.once("error", rejectStart);
    server.listen(port, host, () => {
      const address = server.address();
      const actualPort = typeof address === "object" && address ? address.port : port;
      resolveStart({
        server,
        port: actualPort,
        url: `http://${host}:${actualPort}`,
        setScenario: (patch = {}) => {
          state = { ...DEFAULT_SCENARIO, ...patch };
        },
        resetScenario: () => {
          state = { ...DEFAULT_SCENARIO };
        },
        close: () =>
          new Promise((resolveClose) => server.close(() => resolveClose())),
      });
    });
  });
}

if (process.argv[1] && resolve(process.argv[1]) === __filename) {
  const port = Number(process.env.PORT || 0);
  startTestRecorder({ port }).then((started) => {
    process.stdout.write(`Test recorder serving build/web at ${started.url}/\n`);
    const shutdown = async () => {
      await started.close();
      process.exit(0);
    };
    process.on("SIGINT", shutdown);
    process.on("SIGTERM", shutdown);
  });
}
