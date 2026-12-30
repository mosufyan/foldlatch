// Releases come from CHANGELOG.md: the newest entry is the version, and its text is the release notes.
//   node scripts/ci/release.mjs check     on a pull request: the newest entry must be a version not released yet
//   node scripts/ci/release.mjs publish   after a deploy: puts that entry under Releases on GitHub
import { execFileSync } from "node:child_process"; import { readFileSync } from "node:fs"; import { fileURLToPath } from "node:url";
const numbers = v => /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.exec(v)?.slice(1).map(Number);
const newer = (a, b) => { const x = numbers(a), y = numbers(b); for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i]; return false; };

/** The newest entry: its version and its notes. */
export function newest(text) {
  const [, entry] = text.replace(/\r\n/g, "\n").split(/^## /m), line = entry?.split("\n")[0] ?? "", version = line.split(" ")[0], notes = entry?.slice(line.length).trim();
  if (!numbers(version)) throw new Error(`The newest entry in CHANGELOG.md must start with a version, like "## 1.2.3 (1 January 2027)"`);
  if (!notes) throw new Error(`CHANGELOG.md says nothing about ${version}`);
  return { version, notes };
}
/** Released versions and the commit each one is, from `git ls-remote --tags`. An annotated tag's own line gives way to its commit (^{}). */
export function released(lines) {
  const all = new Map();
  for (const l of lines.split("\n")) { const m = /^([0-9a-f]{40,64})\trefs\/tags\/v(\d+\.\d+\.\d+)(\^\{\})?$/.exec(l); if (m && numbers(m[2]) && (m[3] || !all.has(m[2]))) all.set(m[2], m[1]); }
  return all;
}
/** What is wrong with releasing this version next, or null. */
export function problem(version, tags) {
  if (tags.has(version)) return `${version} is already released. Add an entry with a new version at the top of CHANGELOG.md.`;
  const last = [...tags.keys()].find(v => !newer(version, v)); return last ? `${version} is older than ${last}, which is already released` : null;
}
/** After a deploy: publish the entry, mark a deploy that came without one, or do nothing because this commit is already released. */
export const step = (version, tags, commit) => tags.get(version) === commit ? "done" : problem(version, tags) ? "mark" : "publish";

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const run = (cmd, args, input) => execFileSync(cmd, args, { encoding: "utf8", input, stdio: ["pipe", "pipe", "inherit"] });
  try {
    const { version, notes } = newest(readFileSync(new URL("../../CHANGELOG.md", import.meta.url), "utf8")), tags = released(run("git", ["ls-remote", "--tags", "origin"])), sha = process.env.GITHUB_SHA;
    if (process.argv[2] === "check") { const p = problem(version, tags); if (p) throw new Error(p); console.log(`${version} is ready to release`); }
    else if (process.argv[2] === "publish") {
      const next = step(version, tags, sha), exists = () => { try { execFileSync("gh", ["release", "view", `v${version}`], { stdio: "ignore" }); return true; } catch { return false; } };
      // "done" with no release means an earlier try stopped between the tag and the release.
      if (next === "publish" || (next === "done" && !exists())) { run("gh", ["release", "create", `v${version}`, "--target", sha, "--title", `Foldlatch v${version}`, "--notes-file", "-", "--latest"], notes); console.log(`Released v${version}`); }
      else if (next === "done") console.log(`v${version} is already released from this commit`);
      else { const tag = `site-${new Date().toISOString().slice(0, 16).replace(/[-:]/g, "").replace("T", "-")}-${sha.slice(0, 7)}`; run("git", ["tag", tag]); run("git", ["push", "origin", `refs/tags/${tag}`]); console.log(`::notice::Deployed without a new entry in CHANGELOG.md, so it is only marked as ${tag}`); }
    } else throw new Error("Say check or publish");
  } catch (e) { console.error(`::error::${e.message.split("\n")[0]}`); process.exit(1); }
}
