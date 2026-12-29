import { LOGO } from "./brand.js";

const SITE = "https://vault.mohammedsufyan.com";
const esc = s => String(s).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/**
 * The email that carries a share's code. It names no sender and no file: we don't know them, and the code alone opens nothing.
 * Nothing in it is fetched from anywhere, links aren't tracked, and the code isn't in the subject or preview, so it never shows on a locked phone.
 */
export const message = (from, to, code) => {
  const shown = `${code.slice(0, 4)} ${code.slice(4)}`, digits = esc(shown).split("").map(d => d === " " ? `<td width="14" style="width:14px"></td>` : `<td class="digit" align="center" style="width:38px;height:52px;background:#f7f2ea;border-radius:10px;font:600 28px/52px ui-monospace,'SF Mono',Menlo,Consolas,monospace;color:#1b1d3a">${d}</td><td width="5" style="width:5px"></td>`).join("");
  const step = (n, title, line) => `<tr><td valign="top" width="40" style="padding:0 0 18px"><div class="num" style="width:28px;height:28px;border-radius:14px;background:#ffe7e0;color:#bf3e36;font:700 14px/28px -apple-system,'Segoe UI',Roboto,sans-serif;text-align:center">${n}</div></td><td valign="top" style="padding:3px 0 18px;font:15px/1.5 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#565877" class="soft"><strong class="ink" style="color:#1b1d3a">${title}</strong><br>${line}</td></tr>`;
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark"><title>Your Foldlatch code</title>
<style>
  @media (prefers-color-scheme: dark) {
    .page { background:#11122a !important } .card { background:#1e2044 !important } .ink { color:#f5f0e8 !important } .soft { color:#b9bad4 !important }
    .digit { background:#2a2c58 !important; color:#f5f0e8 !important } .num { background:#3a2430 !important; color:#ff8a70 !important } .note { background:#2a2c58 !important } .link { color:#ff8a70 !important }
  }
  @media (max-width: 480px) { .digit { width:30px !important; height:44px !important; font-size:22px !important; line-height:44px !important } .pad { padding:28px 22px !important } }
</style></head>
<body class="page" style="margin:0;padding:0;background:#f7f2ea">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Someone shared something with you privately. Your code works for 10 minutes.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" class="page" style="background:#f7f2ea"><tr><td align="center" style="padding:32px 14px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px">
  <tr><td style="padding:0 6px 20px"><table role="presentation" cellpadding="0" cellspacing="0"><tr>
    <td><img src="cid:foldlatch-logo" width="40" height="40" alt="" style="display:block;border-radius:10px"></td>
    <td style="padding-left:12px;font:700 20px/1 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#1b1d3a;letter-spacing:-.2px" class="ink">Foldlatch</td>
  </tr></table></td></tr>
  <tr><td class="card pad" style="background:#ffffff;border-radius:22px;padding:36px 34px">
    <h1 class="ink" style="margin:0 0 10px;font:700 26px/1.25 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#1b1d3a;letter-spacing:-.3px">Here’s your code</h1>
    <p class="soft" style="margin:0 0 26px;font:16px/1.55 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#565877">Someone shared something with you privately using Foldlatch. Type this code on the page you opened to unlock it.</p>
    <table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 0 12px"><tr>${digits}</tr></table>
    <p class="soft" style="margin:0 0 30px;font:14px/1.5 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#565877">Works for 10 minutes. Your code is <span class="ink" style="color:#1b1d3a;font-weight:600">${esc(shown)}</span>.</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
      ${step(1, "Go back to the page you opened", "It’s the link the sender gave you. Keep it open while you check your email.")}
      ${step(2, "Type the code", "If it has run out, ask for a new one on the same page.")}
      ${step(3, "Type the password, if there is one", "The sender may give you a password another way, such as a message or a call. It’s never in this email.")}
    </table>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-top:6px"><tr><td class="note" style="background:#f7f2ea;border-radius:14px;padding:16px 18px;font:14px/1.5 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#565877"><span class="soft"><strong class="ink" style="color:#1b1d3a">Keep this code to yourself.</strong> Foldlatch never asks for it by phone, message or email. If you didn’t ask for a code, ignore this email: nothing opens without it.</span></td></tr></table>
  </td></tr>
  <tr><td style="padding:22px 8px 0;font:13px/1.6 -apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#565877" class="soft">
    Everything is unlocked on your own device, so Foldlatch can’t see what was shared. <a class="link" href="${SITE}/#link" style="color:#bf3e36;text-decoration:underline">See how it works</a> · <a class="link" href="${SITE}/privacy" style="color:#bf3e36;text-decoration:underline">Privacy</a>
  </td></tr>
</table></td></tr></table></body></html>`;
  return {
    from, to: [to], subject: "Your Foldlatch code", html,
    text: `Your code is ${shown}\n\nSomeone shared something with you privately using Foldlatch.\n\n1. Go back to the page you opened.\n2. Type the code. It works for 10 minutes.\n3. If the sender gave you a password another way, type it too.\n\nKeep this code to yourself. Foldlatch never asks for it by phone, message or email. If you didn't ask for a code, ignore this email: nothing opens without it.\n\nSee how it works: ${SITE}/#link\n`,
    attachments: [{ filename: "foldlatch.png", content: LOGO, content_type: "image/png", content_id: "foldlatch-logo" }],
  };
};

/**
 * Tells the owner that the person they trust asked for emergency access. It names no one: the server doesn't know who.
 * The subject is plain, so a locked phone shows only that something needs a look.
 */
export const trustMessage = (from, to, days) => {
  const when = days === 1 ? "1 day" : `${days} days`, font = "-apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark"><title>Foldlatch</title>
<style>@media (prefers-color-scheme: dark) { .page { background:#11122a !important } .card { background:#1e2044 !important } .ink { color:#f5f0e8 !important } .soft { color:#b9bad4 !important } .note { background:#2a2c58 !important } .link { color:#ff8a70 !important } } @media (max-width: 480px) { .pad { padding:28px 22px !important } }</style></head>
<body class="page" style="margin:0;padding:0;background:#f7f2ea">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">Open Foldlatch to check. Nothing is released for ${when}.</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" class="page" style="background:#f7f2ea"><tr><td align="center" style="padding:32px 14px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px">
  <tr><td style="padding:0 6px 20px"><table role="presentation" cellpadding="0" cellspacing="0"><tr>
    <td><img src="cid:foldlatch-logo" width="40" height="40" alt="" style="display:block;border-radius:10px"></td>
    <td style="padding-left:12px;font:700 20px/1 ${font};color:#1b1d3a" class="ink">Foldlatch</td></tr></table></td></tr>
  <tr><td class="card pad" style="background:#ffffff;border-radius:22px;padding:36px 34px">
    <h1 class="ink" style="margin:0 0 10px;font:700 26px/1.25 ${font};color:#1b1d3a">Someone asked for emergency access</h1>
    <p class="soft" style="margin:0 0 22px;font:16px/1.55 ${font};color:#565877">The person you chose as your trusted contact has asked for access to your vault. Unless you refuse, they’ll get your recovery key in ${esc(when)}.</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td class="note ink" style="background:#f7f2ea;border-radius:14px;padding:16px 18px;font:15px/1.55 ${font};color:#1b1d3a">
      <span class="ink" style="font-weight:600">If this is fine,</span> do nothing.<br><span class="ink" style="font-weight:600">If not,</span> open Foldlatch, go to Settings, Trusted contact, and tap Refuse.
    </td></tr></table>
  </td></tr>
  <tr><td style="padding:22px 8px 0;font:13px/1.6 ${font};color:#565877" class="soft">You get this email because you added this address when you chose a trusted contact. It was sealed so the server could read it only when they asked. <a class="link" href="${SITE}/privacy" style="color:#bf3e36;text-decoration:underline">Privacy</a></td></tr>
</table></td></tr></table></body></html>`;
  return {
    from, to: [to], subject: "Someone asked for emergency access", html,
    text: `Someone asked for emergency access\n\nThe person you chose as your trusted contact has asked for access to your vault. Unless you refuse, they’ll get your recovery key in ${when}.\n\nIf this is fine, do nothing. If not, open Foldlatch, go to Settings, Trusted contact, and tap Refuse.`,
    attachments: [{ filename: "foldlatch.png", content: LOGO, content_type: "image/png", content_id: "foldlatch-logo" }],
  };
};

/**
 * Tells the owner that storage is filling up, or (`paused`) that uploads have stopped. Only the owner ever gets it; it carries the same look as the other two.
 * `text` is the plain report, one fact a line; it is shown as written, here and in the plain part.
 */
export const alertMessage = (from, to, text, paused = false) => {
  const say = paused ? { subject: "Foldlatch: new uploads are paused", title: "New uploads are paused", preview: "Storage use has passed 95% of the free limit. See when uploads start again.", why: "Storage use has passed 95% of the free limit, so people can’t send new files in shares and chats for now." }
    : { subject: "Foldlatch: file storage is near the free limit", title: "File storage is near the free limit", preview: "Nothing has stopped yet. Have a look when you can.", why: "This is the daily check of what the server stores for shares and chats." };
  const font = "-apple-system,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
  const lines = String(text).split("\n").filter(l => l.trim()).map(l => `<p class="ink" style="margin:0 0 10px;font:15px/1.55 ${font};color:#1b1d3a">${esc(l)}</p>`).join("");
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark"><title>Foldlatch</title>
<style>@media (prefers-color-scheme: dark) { .page { background:#11122a !important } .card { background:#1e2044 !important } .ink { color:#f5f0e8 !important } .soft { color:#b9bad4 !important } .note { background:#2a2c58 !important } } @media (max-width: 480px) { .pad { padding:28px 22px !important } }</style></head>
<body class="page" style="margin:0;padding:0;background:#f7f2ea">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${say.preview}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" class="page" style="background:#f7f2ea"><tr><td align="center" style="padding:32px 14px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px">
  <tr><td style="padding:0 6px 20px"><table role="presentation" cellpadding="0" cellspacing="0"><tr>
    <td><img src="cid:foldlatch-logo" width="40" height="40" alt="" style="display:block;border-radius:10px"></td>
    <td style="padding-left:12px;font:700 20px/1 ${font};color:#1b1d3a" class="ink">Foldlatch</td></tr></table></td></tr>
  <tr><td class="card pad" style="background:#ffffff;border-radius:22px;padding:36px 34px">
    <h1 class="ink" style="margin:0 0 10px;font:700 26px/1.25 ${font};color:#1b1d3a">${say.title}</h1>
    <p class="soft" style="margin:0 0 22px;font:16px/1.55 ${font};color:#565877">${say.why}</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td class="note" style="background:#f7f2ea;border-radius:14px;padding:16px 18px 6px">${lines}</td></tr></table>
  </td></tr>
  <tr><td style="padding:22px 8px 0;font:13px/1.6 ${font};color:#565877" class="soft">Only you get this email. One comes when a limit is close, and another if uploads stop.</td></tr>
</table></td></tr></table></body></html>`;
  return { from, to: [to], subject: say.subject, html, text: `${say.title}\n\n${say.why}\n\n${text}`, attachments: [{ filename: "foldlatch.png", content: LOGO, content_type: "image/png", content_id: "foldlatch-logo" }] };
};
