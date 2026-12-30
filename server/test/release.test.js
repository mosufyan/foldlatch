// Releases come from CHANGELOG.md: which version, which notes, and what happens after a deploy.
import test from "node:test"; import assert from "node:assert/strict"; import { readFileSync } from "node:fs";
import { newest, problem, released, step } from "../../scripts/ci/release.mjs";
const a = "a".repeat(40), b = "b".repeat(40), c = "c".repeat(40), tags = (...v) => new Map(v.map(x => [x, a]));

test("the newest entry gives the version and only its own notes", () => {
  assert.deepEqual(newest("# What changed\n\nWords\n\n## 1.2.0 (1 May 2027)\n\n### New\n- `x` & \"y\" $(z)\n\n## 1.1.0\n\n- old\n"), { version: "1.2.0", notes: "### New\n- `x` & \"y\" $(z)" });
  assert.equal(newest("## 0.1.0\r\n\r\n- one\r\n").notes, "- one");
  for (const bad of ["", "# What changed\n", "## Soon\n- x", "## v1.0.0\n- x", "## 1.0\n- x", "## 1.0.0-beta\n- x", "## 01.0.0\n- x", "## 1.0.0;ls\n- x"]) assert.throws(() => newest(bad), /must start with a version/, bad);
  assert.throws(() => newest("## 1.0.0\n\n## 0.9.0\n- x"), /says nothing about 1.0.0/);
  const real = newest(readFileSync(new URL("../../CHANGELOG.md", import.meta.url), "utf8")); assert.ok(real.notes.length > 40);
});
test("released versions come from tags, and other tags don't count", () => {
  const t = released(`${a}\trefs/tags/v1.0.0\n${b}\trefs/tags/v1.1.0\n${c}\trefs/tags/v1.1.0^{}\n${a}\trefs/tags/site-20261230-0257-214b233\n${a}\trefs/tags/v2\n`);
  assert.deepEqual([...t], [["1.0.0", a], ["1.1.0", c]]); assert.equal(released("").size, 0);
});
test("a version is released once and never goes back", () => {
  assert.equal(problem("0.9.0", tags()), null); assert.equal(problem("0.10.0", tags("0.9.0", "0.2.0")), null, "10 is more than 9"); assert.equal(problem("1.0.0", tags("0.99.99")), null);
  assert.match(problem("0.9.0", tags("0.9.0")), /already released/); assert.match(problem("0.9.1", tags("0.9.0", "0.10.0")), /older than 0.10.0/);
});
test("after a deploy: publish, already done, or only a mark", () => {
  assert.equal(step("0.9.0", tags(), b), "publish"); assert.equal(step("0.9.0", tags("0.9.0"), a), "done"); assert.equal(step("0.9.0", tags("0.9.0"), b), "mark"); assert.equal(step("0.8.0", tags("0.9.0"), b), "mark");
});
