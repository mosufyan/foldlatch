import test from "node:test";
import assert from "node:assert/strict";
import { alertMessage, message, trustMessage } from "../src/mail.js";
const near = { stored: 8.1e9, writes: 312480, reads: 1904233 }, full = { stored: 9.62e9, writes: 871200, reads: 4120877 };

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
  const all = [message("a", "b", "12345678"), trustMessage("a", "b", 7), alertMessage("a", "b", near), alertMessage("a", "b", full, ["stored"])];
  for (const m of all) {
    assert.ok(m.html.includes('src="cid:foldlatch-logo"') && m.attachments[0].content_id === "foldlatch-logo", "the logo travels inside the email");
    assert.ok(!/src="https?:/.test(m.html), "opening it fetches nothing");
    assert.ok(m.html.includes("#f7f2ea") && m.html.includes("#1b1d3a") && m.html.includes("prefers-color-scheme: dark"), "paper, ink and a dark version");
    assert.ok(m.text.length > 20, "a plain version for mail apps that show no pictures");
    // In the dark, text that keeps its ink colour would vanish: everything in ink carries the class that turns it light.
    for (const tag of m.html.match(/<[a-z0-9]+ [^>]*color:#1b1d3a[^>]*>/g) ?? []) assert.ok(/class="[^"]*\b(ink|digit)\b/.test(tag), tag);
  }
});

test("the storage alert shows what is used and what is full", () => {
  const m = alertMessage("a", "owner@example.com", near), p = alertMessage("a", "owner@example.com", full, ["stored"]);
  assert.equal(m.to[0], "owner@example.com"); assert.ok(!m.html.includes("owner@example.com"), "it doesn't repeat the address");
  for (const s of ["8.10 GB", "10 GB", "312,480", "1,000,000", "1,904,233", "10,000,000"]) assert.ok(m.html.includes(s) && m.text.includes(s), s);
  assert.equal(m.subject, "Foldlatch: file storage is near the free limit"); assert.ok(m.html.includes("Nothing has stopped yet") && m.text.includes("Nothing has stopped yet"));
  assert.equal(p.subject, "Foldlatch: new uploads are paused"); assert.ok(!/Nothing has stopped|near the free limit/.test(p.html + p.text), "never says nothing has stopped");
  for (const s of ["9.62 GB", "expired or been deleted", "server/src/usage.js"]) assert.ok(p.html.includes(s) && p.text.includes(s), s);
  assert.ok(m.html.includes("#db9a34") && !m.html.includes("background:#bf3e36"), "amber when close"); assert.ok(p.html.includes("background:#bf3e36"), "red when full");
});
test("bars stay inside their track, empty or overfull", () => {
  const w = u => [...alertMessage("a", "b", u).html.matchAll(/width="(\d+)%" height="10"/g)].map(m => +m[1]);
  assert.deepEqual(w({ stored: 0, writes: 0, reads: 0 }), [1, 1, 1]); assert.deepEqual(w({ stored: 25e9, writes: 1e6, reads: 5e6 }), [100, 100, 50]);
});
test("every email has the brand, the same links and a way to tell it's really us", () => {
  const from = "Foldlatch <codes@contact.example.com>", all = [message(from, "b", "12345678"), trustMessage(from, "b", 7), alertMessage(from, "b", near), alertMessage(from, "b", full, ["stored"])], site = "https://vault.mohammedsufyan.com";
  for (const m of all) {
    assert.ok(m.html.includes("What’s yours stays folded.") && m.html.includes('class="fold"'), "tagline and folded corner");
    for (const p of ["/security", "/privacy", "/support"]) assert.ok(m.html.includes(`href="${site}${p}"`) && m.text.includes(site + p), p);
    assert.ok([...m.html.matchAll(/href="([^"]*)"/g)].every(x => x[1] === site || x[1].startsWith(site + "/")), "links go only to our own site");
    assert.ok(m.html.includes("Emails like this one come only from codes@contact.example.com,") && m.text.includes("Emails like this one come only from codes@contact.example.com,"), "the real sending address, without the name");
    assert.ok(!/<(script|form|button|iframe|input)/i.test(m.html) && !/url\(/.test(m.html), "nothing to run, fill in or fetch");
    assert.ok(Buffer.byteLength(m.html) < 100_000, "Gmail cuts off anything over about 102 KB");
  }
  assert.ok(!message(`<img src=x>"`, "b", "12345678").html.includes("<img src=x>"), "the sender is escaped too");
});
test("the emergency email counts days properly and has no button", () => {
  assert.ok(trustMessage("a", "b", 1).text.includes("in 1 day.")); const m = trustMessage("a", "b", 14); assert.ok(m.html.includes("in 14 days.") && m.text.includes("in 14 days.")); assert.ok(m.html.includes("tap Refuse") && m.html.includes("no button here on purpose"));
});
