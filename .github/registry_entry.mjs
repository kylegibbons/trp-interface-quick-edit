#!/usr/bin/env node
// Write the TrunkRecorder/interfaces entry for the packaged release:
//
//   node .github/registry_entry.mjs [tag] [out dir]
//
// Reads build/web/interface.json and the package's SHA256SUMS, then writes
// <out dir>/<id>.json (trp-quick-edit.json) in the registry's entry format.
// The tag defaults to v<interface.json version> and the output folder to
// $OUT or dist. The commit is $GITHUB_SHA or the checked-out HEAD.
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const src = join(repoRoot, "build", "web");
const args = process.argv.slice(2);

function fail(message) {
  console.error(`::error::${message}`);
  process.exit(1);
}

let manifest;
try {
  manifest = JSON.parse(readFileSync(join(src, "interface.json"), "utf8"));
} catch (error) {
  fail(`cannot read ${src}/interface.json (${error.message})`);
}

const id = manifest.id;
const version = manifest.version;
if (typeof id !== "string" || !/^[a-z0-9][a-z0-9-]{0,63}$/.test(id)) {
  fail(`interface.json: invalid id ${JSON.stringify(id)}`);
}
if (
  typeof version !== "string" ||
  !/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(version)
) {
  fail(`interface.json: invalid version ${JSON.stringify(version)}`);
}
for (const field of ["name", "description", "license"]) {
  if (typeof manifest[field] !== "string" || !manifest[field].trim()) {
    fail(`interface.json: ${field} is required for the registry`);
  }
}

let repository = manifest.repository;
if (typeof repository !== "string") {
  fail("interface.json: repository is required for the registry");
}
repository = repository.trim().replace(/\/+$/, "");
if (repository.endsWith(".git")) {
  repository = repository.slice(0, -4);
}
const repoMatch = /^https:\/\/github\.com\/([A-Za-z0-9-]+)\/([A-Za-z0-9._-]+)$/.exec(
  repository,
);
if (!repoMatch) {
  fail(`interface.json: repository ${JSON.stringify(manifest.repository)} is not https://github.com/<owner>/<repo>`);
}
const owner = repoMatch[1];
repository = `https://github.com/${owner}/${repoMatch[2]}`;

if (manifest.api !== 1) {
  fail(`interface.json: api ${JSON.stringify(manifest.api)} is not 1`);
}
const access = manifest.access ?? "listen";
if (access !== "listen" && access !== "control") {
  fail(`interface.json: access ${JSON.stringify(access)} is not listen or control`);
}

const tag = args[0] || `v${version}`;
if (tag !== `v${version}`) {
  fail(`tag ${tag} does not match interface.json version ${version}`);
}

const outArg = args[1] ?? process.env.OUT ?? "dist";
const out = resolve(repoRoot, outArg);
if (!existsSync(join(out, "SHA256SUMS"))) {
  fail(`${outArg}/SHA256SUMS is missing; run .github/package.sh first`);
}

let commit = process.env.GITHUB_SHA;
if (!commit) {
  try {
    commit = execFileSync("git", ["-C", repoRoot, "rev-parse", "HEAD"], {
      encoding: "utf8",
    }).trim();
  } catch (error) {
    fail(`cannot determine the release commit (${error.message})`);
  }
}
if (!/^(?:[0-9a-f]{40}|[0-9a-f]{64})$/.test(commit)) {
  fail(`release commit ${JSON.stringify(commit)} is not a full SHA`);
}

const tier =
  process.env.REGISTRY_TIER ??
  (owner === "TrunkRecorder" ? "official" : "community");
if (tier !== "official" && tier !== "community") {
  fail(`REGISTRY_TIER ${JSON.stringify(tier)} is not official or community`);
}
if (tier === "official" && owner !== "TrunkRecorder") {
  fail("only interfaces in the TrunkRecorder organization can be official");
}

const sums = new Map();
for (const line of readFileSync(join(out, "SHA256SUMS"), "utf8").split(/\r?\n/)) {
  const parts = line.trim().split(/\s+/);
  if (parts.length === 2) {
    sums.set(parts[1].replace(/^\*/, ""), parts[0].toLowerCase());
  }
}

function verifiedSha(name) {
  const expected = sums.get(name);
  if (!expected) {
    fail(`${outArg}/SHA256SUMS does not list ${name}`);
  }
  const file = join(out, name);
  if (!existsSync(file)) {
    fail(`${outArg}/${name} is missing`);
  }
  const actual = createHash("sha256").update(readFileSync(file)).digest("hex");
  if (actual !== expected) {
    fail(`${outArg}/${name} does not match SHA256SUMS`);
  }
  return expected;
}

const releaseUrl = (name) =>
  `${repository}/releases/download/${tag}/${name}`;
const folder = `${id}-${version}`;
const assetName = `${folder}.zip`;
const asset = {
  url: releaseUrl(assetName),
  sha256: verifiedSha(assetName),
};

const shots = manifest.screenshots ?? [];
if (!Array.isArray(shots)) {
  fail("interface.json: screenshots should be a list");
}
const screenshots = [];
for (const shot of shots) {
  if (!shot || typeof shot.path !== "string") {
    fail("interface.json: screenshots should be a list of { \"path\", \"caption\" }");
  }
  const base = shot.path.split("/").pop();
  const name = `${folder}-${base}`;
  const entryShot = {
    url: releaseUrl(name),
    sha256: verifiedSha(name),
  };
  if (shot.caption) {
    if (typeof shot.caption !== "string") {
      fail(`interface.json: caption for ${shot.path} is not text`);
    }
    entryShot.caption = shot.caption;
  }
  screenshots.push(entryShot);
}

const entry = {
  id,
  name: manifest.name,
  description: manifest.description,
  repository,
};
if (manifest.homepage) {
  if (
    typeof manifest.homepage !== "string" ||
    !manifest.homepage.startsWith("https://")
  ) {
    fail("interface.json: homepage must be an https:// URL");
  }
  entry.homepage = manifest.homepage;
}
entry.license = manifest.license;
entry.tier = tier;
entry.version = version;
entry.api = manifest.api;
entry.access = access;
entry.tag = tag;
entry.commit = commit;
entry.asset = asset;
if (screenshots.length > 0) {
  entry.screenshots = screenshots;
}

const destination = join(out, `${id}.json`);
writeFileSync(destination, `${JSON.stringify(entry, null, 2)}\n`);
console.log(`Wrote ${outArg}/${id}.json (${tag}, ${tier})`);
