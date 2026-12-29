#!/usr/bin/env node

import { spawn, spawnSync } from "node:child_process";
import { createReadStream, existsSync, statSync } from "node:fs";
import { createServer, request as httpRequest } from "node:http";
import { request as httpsRequest } from "node:https";
import { extname, join, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const repoRoot = resolve(__filename, "..", "..");
const webRoot = join(repoRoot, "build", "web");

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

const PROXY_PREFIXES = ["/api", "/calls", "/signin", "/signout", "/app", "/.well-known"];

function usage() {
  return `Usage: node tool/local_test.mjs <recorder-url> [options]

Builds the interface (unless --no-build), serves it from a local same-origin
proxy in front of the specified recorder, and opens it in a browser for manual
testing. The proxy forwards /api, /calls, /signin, /app, and /.well-known to
the recorder, including WebSocket upgrades, and rewrites the Origin header to
the recorder's origin so the recorder accepts the page.

Options:
  --recorder <url>    Recorder URL, e.g. http://127.0.0.1:8080
  --no-build          Use build/web without rebuilding it first
  --host <host>       Local listen address (default: 127.0.0.1)
  --port <port>       Local listen port (default: 8090; 0 picks a free port)
  --browser <path>    Browser executable to open (default: system browser)
  --no-open           Print the local URL without opening a browser
  -h, --help          Show this help

Example:
  node tool/local_test.mjs http://127.0.0.1:8080
  node tool/local_test.mjs http://127.0.0.1:8081 --no-build --no-open
`;
}

function parseArgs(argv) {
  const options = {
    recorder: null,
    build: true,
    host: "127.0.0.1",
    port: 8090,
    browser: null,
    open: true,
    help: false,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    const nextValue = () => {
      const value = argv[index + 1];
      if (value == null) {
        throw new Error(`Missing value for ${arg}`);
      }
      index += 1;
      return value;
    };
    switch (arg) {
      case "-h":
      case "--help":
        options.help = true;
        break;
      case "--recorder":
        options.recorder = nextValue();
        break;
      case "--no-build":
        options.build = false;
        break;
      case "--host":
        options.host = nextValue();
        break;
      case "--port":
        options.port = Number(nextValue());
        if (!Number.isInteger(options.port) || options.port < 0 || options.port > 65535) {
          throw new Error("--port must be an integer from 0 to 65535");
        }
        break;
      case "--browser":
        options.browser = nextValue();
        break;
      case "--no-open":
        options.open = false;
        break;
      default:
        if (arg.startsWith("-")) {
          throw new Error(`Unknown option: ${arg}`);
        }
        if (options.recorder != null) {
          throw new Error(`Unexpected argument: ${arg}`);
        }
        options.recorder = arg;
        break;
    }
  }
  return options;
}

function normalizeRecorderUrl(input) {
  const withScheme = input.includes("://") ? input : `http://${input}`;
  const url = new URL(withScheme);
  if (url.protocol !== "http:" && url.protocol !== "https:") {
    throw new Error("Recorder URL must use http:// or https://");
  }
  const basePath = url.pathname === "/" ? "" : url.pathname.replace(/\/+$/, "");
  return {
    url,
    protocol: url.protocol,
    hostname: url.hostname,
    port: url.port || (url.protocol === "https:" ? "443" : "80"),
    host: url.host,
    origin: url.origin,
    basePath,
  };
}

function runBuild() {
  console.log("> dart run tool/build_interface.dart");
  const result = spawnSync("dart", ["run", "tool/build_interface.dart"], {
    cwd: repoRoot,
    stdio: "inherit",
  });
  if (result.error) {
    throw result.error;
  }
  if (result.status !== 0) {
    throw new Error(`Build failed with exit code ${result.status}`);
  }
}

function shouldProxy(pathname) {
  return PROXY_PREFIXES.some(
    (prefix) => pathname === prefix || pathname.startsWith(`${prefix}/`),
  );
}

function joinRecorderPath(basePath, requestPath) {
  return `${basePath}${requestPath}`;
}

function rewriteLocalUrl(value, localOrigin, recorderOrigin) {
  if (!value) {
    return value;
  }
  try {
    const parsed = new URL(value);
    if (parsed.origin === recorderOrigin) {
      return `${localOrigin}${parsed.pathname}${parsed.search}${parsed.hash}`;
    }
  } catch {
    // Relative URL: leave it for the local origin.
  }
  return value;
}

function forwardHeaders(headers, localOrigin, recorder) {
  const forwarded = { ...headers };
  forwarded.host = recorder.host;
  if (forwarded.origin) {
    forwarded.origin = recorder.origin;
  }
  if (forwarded.referer) {
    try {
      const referer = new URL(forwarded.referer);
      if (referer.origin === localOrigin) {
        forwarded.referer = `${recorder.origin}${referer.pathname}${referer.search}`;
      }
    } catch {
      // Ignore a malformed referer.
    }
  }
  delete forwarded["x-forwarded-host"];
  delete forwarded["x-forwarded-proto"];
  return forwarded;
}

function proxyHttp(req, res, recorder, localOrigin) {
  const transport = recorder.protocol === "https:" ? httpsRequest : httpRequest;
  const upstreamPath = joinRecorderPath(recorder.basePath, req.url ?? "/");
  const proxyReq = transport(
    {
      protocol: recorder.protocol,
      hostname: recorder.hostname,
      port: recorder.port,
      method: req.method,
      path: upstreamPath,
      headers: forwardHeaders(req.headers, localOrigin, recorder),
    },
    (proxyRes) => {
      const responseHeaders = { ...proxyRes.headers };
      if (responseHeaders.location) {
        responseHeaders.location = Array.isArray(responseHeaders.location)
          ? responseHeaders.location.map((value) =>
              rewriteLocalUrl(value, localOrigin, recorder.origin),
            )
          : rewriteLocalUrl(
              responseHeaders.location,
              localOrigin,
              recorder.origin,
            );
      }
      if (proxyRes.statusMessage) {
        res.writeHead(
          proxyRes.statusCode ?? 502,
          proxyRes.statusMessage,
          responseHeaders,
        );
      } else {
        res.writeHead(proxyRes.statusCode ?? 502, responseHeaders);
      }
      proxyRes.pipe(res);
    },
  );
  proxyReq.on("error", (error) => {
    if (!res.headersSent) {
      res.writeHead(502, { "Content-Type": "text/plain; charset=utf-8" });
    }
    res.end(`Recorder proxy error: ${error.message}`);
  });
  req.on("aborted", () => proxyReq.destroy());
  req.pipe(proxyReq);
}

function proxyUpgrade(req, clientSocket, head, recorder, localOrigin) {
  const transport = recorder.protocol === "https:" ? httpsRequest : httpRequest;
  const upstreamPath = joinRecorderPath(recorder.basePath, req.url ?? "/");
  const proxyReq = transport({
    protocol: recorder.protocol,
    hostname: recorder.hostname,
    port: recorder.port,
    method: req.method,
    path: upstreamPath,
    headers: forwardHeaders(req.headers, localOrigin, recorder),
  });

  proxyReq.on("upgrade", (proxyRes, proxySocket, proxyHead) => {
    let response = `HTTP/1.1 ${proxyRes.statusCode ?? 101} ${proxyRes.statusMessage ?? "Switching Protocols"}\r\n`;
    for (let index = 0; index < proxyRes.rawHeaders.length; index += 2) {
      response += `${proxyRes.rawHeaders[index]}: ${proxyRes.rawHeaders[index + 1]}\r\n`;
    }
    response += "\r\n";
    clientSocket.write(response);
    if (proxyHead && proxyHead.length > 0) {
      clientSocket.write(proxyHead);
    }
    if (head && head.length > 0) {
      proxySocket.write(head);
    }
    proxySocket.pipe(clientSocket);
    clientSocket.pipe(proxySocket);
    const closeBoth = () => {
      proxySocket.destroy();
      clientSocket.destroy();
    };
    proxySocket.on("error", closeBoth);
    clientSocket.on("error", closeBoth);
    proxySocket.on("close", () => clientSocket.destroy());
    clientSocket.on("close", () => proxySocket.destroy());
  });

  proxyReq.on("response", (proxyRes) => {
    let response = `HTTP/1.1 ${proxyRes.statusCode ?? 500} ${proxyRes.statusMessage ?? ""}\r\n`;
    for (let index = 0; index < proxyRes.rawHeaders.length; index += 2) {
      response += `${proxyRes.rawHeaders[index]}: ${proxyRes.rawHeaders[index + 1]}\r\n`;
    }
    response += "\r\n";
    clientSocket.write(response);
    proxyRes.pipe(clientSocket);
  });

  proxyReq.on("error", (error) => {
    if (!clientSocket.destroyed) {
      clientSocket.write(
        `HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nRecorder proxy error: ${error.message}`,
      );
      clientSocket.end();
    }
  });

  proxyReq.end();
}

function safeChild(parent, relativePath) {
  const parentResolved = resolve(parent);
  const candidate = resolve(parentResolved, `.${sep}${relativePath}`);
  if (candidate !== parentResolved && !candidate.startsWith(`${parentResolved}${sep}`)) {
    return null;
  }
  return candidate;
}

function findStaticFile(pathname) {
  let relative = pathname === "/" ? "index.html" : pathname.slice(1);
  let file = safeChild(webRoot, relative);
  if (file && existsSync(file) && statSync(file).isFile()) {
    return file;
  }
  if (!extname(pathname)) {
    const indexFile = join(webRoot, "index.html");
    if (existsSync(indexFile)) {
      return indexFile;
    }
  }
  return null;
}

function serveStatic(file, method, response) {
  const type = MIME_TYPES[extname(file).toLowerCase()] ?? "application/octet-stream";
  response.writeHead(200, {
    "Content-Type": type,
    "Cache-Control": "no-store",
  });
  if (method === "HEAD") {
    response.end();
    return;
  }
  createReadStream(file).pipe(response);
}

function openBrowser(url, browserPath) {
  let command;
  let args;
  if (browserPath) {
    command = browserPath;
    args = [url];
  } else if (process.platform === "darwin") {
    command = "open";
    args = [url];
  } else if (process.platform === "win32") {
    command = "cmd";
    args = ["/c", "start", "", url];
  } else {
    command = "xdg-open";
    args = [url];
  }
  try {
    const child = spawn(command, args, {
      detached: true,
      stdio: "ignore",
    });
    child.on("error", () => {});
    child.unref();
  } catch {
    // The printed URL is enough if no browser opener is available.
  }
}

async function main() {
  let options;
  try {
    options = parseArgs(process.argv.slice(2));
  } catch (error) {
    console.error(String(error.message ?? error));
    console.error(usage());
    process.exitCode = 2;
    return;
  }
  if (options.help) {
    console.log(usage());
    return;
  }
  if (!options.recorder) {
    console.error("A recorder URL is required.\n");
    console.error(usage());
    process.exitCode = 2;
    return;
  }

  let recorder;
  try {
    recorder = normalizeRecorderUrl(options.recorder);
  } catch (error) {
    console.error(String(error.message ?? error));
    process.exitCode = 2;
    return;
  }

  if (options.build) {
    try {
      runBuild();
    } catch (error) {
      console.error(error?.stack ?? String(error));
      process.exitCode = 1;
      return;
    }
  }

  if (!existsSync(join(webRoot, "index.html"))) {
    console.error(
      `build/web/index.html is missing. Run "dart run tool/build_interface.dart" or omit --no-build.`,
    );
    process.exitCode = 1;
    return;
  }

  let localOrigin = "";
  const server = createServer((req, res) => {
    try {
      const requestUrl = new URL(req.url ?? "/", localOrigin || "http://localhost");
      let pathname;
      try {
        pathname = decodeURIComponent(requestUrl.pathname);
      } catch {
        res.writeHead(400, { "Content-Type": "text/plain; charset=utf-8" });
        res.end("Bad path");
        return;
      }
      if (shouldProxy(pathname)) {
        proxyHttp(req, res, recorder, localOrigin);
        return;
      }
      const file = findStaticFile(pathname);
      if (file) {
        serveStatic(file, req.method ?? "GET", res);
        return;
      }
      if (extname(pathname)) {
        // Unknown files can belong to the recorder (for example fixture files).
        proxyHttp(req, res, recorder, localOrigin);
        return;
      }
      const indexFile = join(webRoot, "index.html");
      serveStatic(indexFile, req.method ?? "GET", res);
    } catch (error) {
      if (!res.headersSent) {
        res.writeHead(500, { "Content-Type": "text/plain; charset=utf-8" });
      }
      res.end(`Local test server error: ${String(error)}`);
    }
  });

  server.on("upgrade", (req, clientSocket, head) => {
    try {
      const requestUrl = new URL(req.url ?? "/", localOrigin || "http://localhost");
      const pathname = decodeURIComponent(requestUrl.pathname);
      if (!shouldProxy(pathname)) {
        clientSocket.destroy();
        return;
      }
      proxyUpgrade(req, clientSocket, head, recorder, localOrigin);
    } catch {
      clientSocket.destroy();
    }
  });

  await new Promise((resolveListen, rejectListen) => {
    server.once("error", rejectListen);
    server.listen(options.port, options.host, () => {
      const address = server.address();
      const actualPort =
        typeof address === "object" && address ? address.port : options.port;
      const displayHost =
        options.host === "0.0.0.0" || options.host === "::"
          ? "127.0.0.1"
          : options.host;
      localOrigin = `http://${displayHost}:${actualPort}`;
      resolveListen();
    });
  }).catch((error) => {
    console.error(`Could not listen: ${error.message}`);
    process.exitCode = 1;
  });

  if (process.exitCode) {
    server.close();
    return;
  }

  console.log(`Recorder: ${recorder.origin}`);
  console.log(`Local interface: ${localOrigin}/`);
  console.log("Press Ctrl+C to stop.");

  if (options.open) {
    openBrowser(`${localOrigin}/`, options.browser);
  }

  const shutdown = () => {
    try {
      server.close();
    } catch {
      // ignore
    }
    process.exit(0);
  };
  process.on("SIGINT", shutdown);
  process.on("SIGTERM", shutdown);
}

await main();
