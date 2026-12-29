#!/usr/bin/env node
// Determine a release version for the Release workflow.
//
// Usage: node .github/release_version.mjs <ref> <ref_name> <run_number>
//
// - A tag ref (`refs/tags/v1.2.3` or `refs/tags/v1.2.3-beta.1`) uses the tag's
//   version and marks versions with a prerelease suffix as GitHub prereleases.
// - The `dev` branch gets the next minor prerelease version,
//   `<major>.<minor+1>.0-dev.<run_number>`, and rewrites app_version.dart so the
//   built interface and its header report that version.
//
// Writes version, tag and prerelease outputs to $GITHUB_OUTPUT when set.
import { appendFileSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const versionFile = join(root, "lib", "app", "app_version.dart");
const versionPattern = /const String appVersion = '([^']+)';/;
const semver = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/;

function fail(message) {
  console.error(`::error::${message}`);
  process.exit(1);
}

const args = process.argv.slice(2);
if (args.length !== 3) {
  fail("usage: release_version.mjs <ref> <ref_name> <run_number>");
}
const [ref, refName, runNumber] = args;

const source = readFileSync(versionFile, "utf8");
const match = source.match(versionPattern);
if (!match) {
  fail(`could not read appVersion from ${versionFile}`);
}

const current = match[1];
let version;
let prerelease;

if (ref === "refs/heads/dev") {
  if (!semver.test(current)) {
    fail(`appVersion '${current}' is not a semver version`);
  }
  if (!/^\d+$/.test(runNumber)) {
    fail(`run number '${runNumber}' is not a number`);
  }
  const parts = current.match(/^(\d+)\.(\d+)\.\d+/);
  const major = Number(parts[1]);
  const minor = Number(parts[2]);
  version = `${major}.${minor + 1}.0-dev.${runNumber}`;
  prerelease = "true";
  writeFileSync(
    versionFile,
    source.replace(versionPattern, `const String appVersion = '${version}';`),
  );
} else if (ref.startsWith("refs/tags/") || refName.startsWith("v")) {
  if (!refName.startsWith("v")) {
    fail(`tag '${refName}' must start with v`);
  }
  version = refName.slice(1);
  if (!semver.test(version)) {
    fail(`tag '${refName}' is not v<semver>`);
  }
  prerelease = version.includes("-") ? "true" : "false";
} else {
  fail(`unsupported release ref '${ref}'`);
}

const outputs = [
  `version=${version}`,
  `tag=v${version}`,
  `prerelease=${prerelease}`,
];
if (process.env.GITHUB_OUTPUT) {
  appendFileSync(process.env.GITHUB_OUTPUT, `${outputs.join("\n")}\n`);
} else {
  console.log(outputs.join("\n"));
}
console.log(`Release version ${version} (prerelease=${prerelease})`);
