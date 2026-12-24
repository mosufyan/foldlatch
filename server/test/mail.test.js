import test from "node:test";
import assert from "node:assert/strict";
import { message } from "../src/mail.js";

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
