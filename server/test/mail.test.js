import test from "node:test";
import assert from "node:assert/strict";
import { alertMessage, message, trustMessage } from "../src/mail.js";

test("the code email is branded, private and safe to show", () => {
  const m = message("Foldlatch <codes@example.com>", "ben@example.com", "12345678");
  assert.equal(m.subject, "Your Foldlatch code", "the code never shows in the subject or on a locked phone");
  assert.ok(!m.html.match(/<div style="display:none[^<]*1234/), "nor in the preview line");
  assert.ok(m.html.includes("1234 5678") && m.text.includes("1234 5678"));
  assert.ok(!/src="https?:/.test(m.html), "opening it fetches nothing");
  assert.equal(m.attachments[0].content_id, "foldlatch-logo"); assert.ok(m.html.includes('src="cid:foldlatch-logo"'));
  assert.ok(!m.html.includes("ben@example.com"), "it doesn't repeat the address");
  const odd = message("a", "b", "<b>&\"'x"); assert.ok(!odd.html.includes("<b>&") && odd.html.includes("&lt;b&gt;"), "anything odd is escaped");
});

test("every email carries the same branding, fetches nothing and reads in the dark", () => {
  const all = [message("a", "b", "12345678"), trustMessage("a", "b", 7), alertMessage("a", "b", "Files: 8.1 GB of 10 GB\nWrites: 12%"), alertMessage("a", "b", "Files: 9.6 GB of 10 GB", true)];
  for (const m of all) {
    assert.ok(m.html.includes('src="cid:foldlatch-logo"') && m.attachments[0].content_id === "foldlatch-logo", "the logo travels inside the email");
    assert.ok(!/src="https?:/.test(m.html), "opening it fetches nothing");
    assert.ok(m.html.includes("#f7f2ea") && m.html.includes("#1b1d3a") && m.html.includes("prefers-color-scheme: dark"), "paper, ink and a dark version");
    assert.ok(m.text.length > 20, "a plain version for mail apps that show no pictures");
    // In the dark, text that keeps its ink colour would vanish: everything in ink carries the class that turns it light.
    for (const tag of m.html.match(/<[a-z0-9]+ [^>]*color:#1b1d3a[^>]*>/g) ?? []) assert.ok(/class="[^"]*\b(ink|digit)\b/.test(tag), tag);
  }
});

test("the storage alert shows the report as written and escapes it", () => {
  const m = alertMessage("a", "owner@example.com", "Files: 8.1 GB of 10 GB\n\n<script>x</script>");
  assert.equal(m.to[0], "owner@example.com"); assert.ok(m.html.includes("Files: 8.1 GB of 10 GB"));
  assert.ok(!m.html.includes("<script>") && m.html.includes("&lt;script&gt;"));
  assert.ok(!m.html.includes("owner@example.com"), "it doesn't repeat the address");
});

test("the paused alert never says nothing has stopped", () => {
  const near = alertMessage("a", "b", "x"), paused = alertMessage("a", "b", "<b>9.6 GB</b>", true);
  assert.equal(near.subject, "Foldlatch: file storage is near the free limit"); assert.ok(near.html.includes("Nothing has stopped yet"));
  assert.equal(paused.subject, "Foldlatch: new uploads are paused"); assert.ok(!/Nothing has stopped|near the free limit/.test(paused.html + paused.text));
  assert.ok(paused.html.includes(">New uploads are paused</h1>") && paused.text.startsWith("New uploads are paused")); assert.ok(!paused.html.includes("<b>9.6"), "still escaped");
});
