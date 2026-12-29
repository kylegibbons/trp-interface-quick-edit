// Package build/web as a release, in the files the recorder and the registry
// look for. Run through .github/package.sh:
//
//   <id>-<version>.zip           one folder, <id>-<version>/, holding
//                                build/web's files (hidden ones left out)
//   <id>-<version>-<file name>   each screenshot interface.json lists, again on
//                                its own, so the store can show it
//   SHA256SUMS                   every file's checksum
//
// The zip is the same every time for the same files: sorted, with fixed times
// and permissions. Output is deterministic and needs only Node.js.
import { createHash } from "node:crypto";
import {
  existsSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import {
  dirname,
  isAbsolute,
  join,
  relative,
  resolve,
  sep,
} from "node:path";
import { fileURLToPath } from "node:url";
import { deflateRawSync } from "node:zlib";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const srcLabel = "build/web";
const src = join(repoRoot, "build", "web");
const outArg = process.env.OUT ?? "dist";
const out = resolve(repoRoot, outArg);
const defaultOut = resolve(repoRoot, "dist");
const tag = process.argv[2] ?? "";

// The recorder's limits (docs/interfaces/publishing.md).
const maxScreenshots = 6;
const maxScreenshot = 2 << 20;
const images = new Set(["png", "jpg", "jpeg", "webp"]);

// The time of every file in the zip: fixed, so the same files make the same zip.
const whenTime = 0x0000;
const whenDate = 0x5021; // 2020-01-01 00:00:00 in DOS format.

function fail(message) {
  // ::error:: shows on the workflow run's page; harmless in a terminal.
  console.error(`::error::${message}`);
  process.exit(1);
}

function warn(message) {
  console.error(`::warning::${message}`);
}

function compare(a, b) {
  return a < b ? -1 : a > b ? 1 : 0;
}

const crcTable = new Uint32Array(256);
for (let n = 0; n < 256; n++) {
  let c = n;
  for (let k = 0; k < 8; k++) {
    c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  }
  crcTable[n] = c >>> 0;
}

function crc32(data) {
  let c = 0xffffffff;
  for (let i = 0; i < data.length; i++) {
    c = crcTable[(c ^ data[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeZip(entries) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;

  for (const { name, data } of entries) {
    const nameBytes = Buffer.from(name, "utf8");
    if (nameBytes.length > 0xffff) {
      throw new Error(`zip entry name is too long: ${name}`);
    }
    const compressed = deflateRawSync(data, { level: 9 });
    const checksum = crc32(data);

    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6);
    local.writeUInt16LE(8, 8);
    local.writeUInt16LE(whenTime, 10);
    local.writeUInt16LE(whenDate, 12);
    local.writeUInt32LE(checksum, 14);
    local.writeUInt32LE(compressed.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBytes.length, 26);
    local.writeUInt16LE(0, 28);
    localParts.push(local, nameBytes, compressed);

    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(0x0314, 4); // Unix, version 2.0
    central.writeUInt16LE(20, 6);
    central.writeUInt16LE(0x0800, 8);
    central.writeUInt16LE(8, 10);
    central.writeUInt16LE(whenTime, 12);
    central.writeUInt16LE(whenDate, 14);
    central.writeUInt32LE(checksum, 16);
    central.writeUInt32LE(compressed.length, 20);
    central.writeUInt32LE(data.length, 24);
    central.writeUInt16LE(nameBytes.length, 28);
    central.writeUInt16LE(0, 30);
    central.writeUInt16LE(0, 32);
    central.writeUInt16LE(0, 34);
    central.writeUInt16LE(0, 36);
    central.writeUInt32LE((0o100644 << 16) >>> 0, 38);
    central.writeUInt32LE(offset, 42);
    centralParts.push(central, nameBytes);

    offset += local.length + nameBytes.length + compressed.length;
  }

  const central = Buffer.concat(centralParts);
  if (entries.length > 0xffff) {
    throw new Error("zip has too many files");
  }
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(central.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);

  return Buffer.concat([...localParts, central, eocd]);
}

function walk(dir, rel, files) {
  const entries = readdirSync(dir, { withFileTypes: true }).sort((a, b) =>
    compare(a.name, b.name),
  );
  for (const entry of entries) {
    if (entry.name.startsWith(".")) {
      continue;
    }
    const full = join(dir, entry.name);
    const relPath = rel ? `${rel}/${entry.name}` : entry.name;
    const info = lstatSync(full);
    if (info.isSymbolicLink()) {
      fail(`${srcLabel}/${relPath} is a symbolic link; the recorder refuses them`);
    }
    if (info.isDirectory()) {
      walk(full, relPath, files);
    } else if (info.isFile()) {
      files.push(relPath);
    }
  }
}

let manifest;
try {
  manifest = JSON.parse(readFileSync(join(src, "interface.json"), "utf8"));
} catch (error) {
  if (error && error.code === "ENOENT") {
    fail(`${srcLabel}/interface.json is missing; build the web interface first`);
  }
  if (error instanceof SyntaxError) {
    fail(`${srcLabel}/interface.json isn't readable JSON (${error.message})`);
  }
  fail(`${srcLabel}/interface.json isn't readable (${error.message})`);
}
if (manifest === null || typeof manifest !== "object" || Array.isArray(manifest)) {
  fail(`${srcLabel}/interface.json should be a JSON object`);
}
if (!existsSync(join(src, "index.html")) || !statSync(join(src, "index.html")).isFile()) {
  fail(`${srcLabel}/index.html is missing: it's the page the interface opens on`);
}

const id = manifest.id;
const version = manifest.version;
if (
  typeof id !== "string" ||
  !/^[a-z0-9][a-z0-9-]{0,63}$/.test(id) ||
  id.length > 64
) {
  fail(
    `interface.json: id ${JSON.stringify(id)}: lowercase letters, digits and -, not starting with -, up to 64`,
  );
}
if (typeof version !== "string" || !/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/.test(version)) {
  fail(
    `interface.json: version ${JSON.stringify(version)}: semver, like 1.0.0`,
  );
}
if (tag && tag !== `v${version}`) {
  fail(
    `the tag is ${tag}, but interface.json's version is ${version}: tag v${version}, or change the version`,
  );
}
if (typeof manifest.name !== "string" || !manifest.name.trim()) {
  fail("interface.json: name is empty");
}
if (manifest.api !== 1) {
  fail(`interface.json: api ${JSON.stringify(manifest.api)}: the interface API is 1`);
}
const access = manifest.access ?? "listen";
if (access !== "listen" && access !== "control") {
  fail("interface.json: access is listen or control");
}
for (const key of ["description", "license"]) {
  if (!manifest[key]) {
    warn(`interface.json has no ${key}: the registry needs one to list it`);
  }
}

// Screenshots: files in the folder, of a type the store shows, small enough,
// each with a file name of its own (it's released under that name).
const shots = manifest.screenshots ?? [];
if (
  !Array.isArray(shots) ||
  !shots.every(
    (shot) => shot !== null && typeof shot === "object" && !Array.isArray(shot),
  )
) {
  fail('interface.json: screenshots is a list of { "path", "caption" }');
}
if (shots.length > maxScreenshots) {
  fail(`interface.json: at most ${maxScreenshots} screenshots`);
}
const names = new Map();
for (const shot of shots) {
  const screenPath = shot.path;
  const pathOk = typeof screenPath === "string" && screenPath.length > 0;
  const parts = pathOk ? screenPath.split("/") : [""];
  if (
    !pathOk ||
    screenPath.startsWith("/") ||
    screenPath.includes("\\") ||
    parts.some(
      (part) =>
        part === "" ||
        part === "." ||
        part === ".." ||
        part.startsWith("."),
    )
  ) {
    fail(
      `interface.json: screenshot ${JSON.stringify(screenPath)}: a path in ${srcLabel}/ like screenshots/main.png (no leading /, no .., nothing hidden)`,
    );
  }
  const base = parts[parts.length - 1];
  const dot = base.lastIndexOf(".");
  const extension = dot === -1 ? "" : base.slice(dot + 1).toLowerCase();
  if (!images.has(extension)) {
    fail(`interface.json: screenshot ${screenPath}: a .png, .jpg or .webp`);
  }
  const caption = shot.caption === undefined ? "" : shot.caption;
  if (typeof caption !== "string") {
    fail(`interface.json: screenshot ${screenPath}: its caption should be text`);
  }
  const file = join(src, screenPath);
  let info;
  try {
    info = lstatSync(file);
  } catch {
    fail(`interface.json: screenshot ${screenPath} isn't a file in ${srcLabel}/`);
  }
  if (info.isSymbolicLink() || !info.isFile()) {
    fail(`interface.json: screenshot ${screenPath} isn't a file in ${srcLabel}/`);
  }
  if (info.size > maxScreenshot) {
    fail(
      `${srcLabel}/${screenPath}: over ${maxScreenshot >> 20} MB; the store won't show it`,
    );
  }
  if (names.has(base)) {
    fail(
      `interface.json: screenshots ${names.get(base)} and ${screenPath} have the same file name; each is released under its own`,
    );
  }
  names.set(base, screenPath);
}

// The files: everything but hidden ones (.DS_Store, .last_build_id…), which aren't served.
const files = [];
walk(src, "", files);
files.sort(compare);
for (const reserved of ["api", "calls"]) {
  if (files.some((file) => file.split("/")[0] === reserved)) {
    fail(
      `${srcLabel}/${reserved}/: /${reserved}/ is the recorder's, so nothing there would be served`,
    );
  }
}

// dist/ is this script's to empty; anywhere else must be new or empty.
if (existsSync(out)) {
  if (!statSync(out).isDirectory()) {
    fail(`${outArg} isn't a directory`);
  }
  if (readdirSync(out).length > 0) {
    if (out !== defaultOut) {
      fail(`${outArg} isn't empty: package into a new or empty folder`);
    }
    for (const name of readdirSync(out)) {
      rmSync(join(out, name), { recursive: true, force: true });
    }
  }
}
mkdirSync(out, { recursive: true });

const outLabel = isAbsolute(outArg)
  ? outArg
  : relative(repoRoot, out).split(sep).join("/");
const top = `${id}-${version}`;
const zipName = `${top}.zip`;
const zipEntries = files.map((file) => ({
  name: `${top}/${file}`,
  data: readFileSync(join(src, ...file.split("/"))),
}));
writeFileSync(join(out, zipName), makeZip(zipEntries));

const made = [zipName];
for (const shot of shots) {
  const base = shot.path.split("/").pop();
  const name = `${top}-${base}`;
  writeFileSync(join(out, name), readFileSync(join(src, ...shot.path.split("/"))));
  made.push(name);
}

const sums = made
  .slice()
  .sort(compare)
  .map((name) => {
    const digest = createHash("sha256")
      .update(readFileSync(join(out, name)))
      .digest("hex");
    return `${digest}  ${name}\n`;
  })
  .join("");
writeFileSync(join(out, "SHA256SUMS"), sums);
console.log(
  `${outLabel}/${zipName}: ${files.length} files, ${shots.length} screenshot${shots.length === 1 ? "" : "s"}`,
);
process.stdout.write(sums);
