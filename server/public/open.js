// Lives at window.openShare. Decrypts in the browser: the key after "#" is read here and never sent.
"use strict";
(() => {
  const enc = new TextEncoder(), dec = new TextDecoder();
  const unb64 = s => Uint8Array.from(atob(s.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0));
  const b64u = b => btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");

  /** root key = HKDF(link secret + optional spoken password). Three separate keys come from it. */
  async function keys(secret, id, password) {
    const material = new Uint8Array(password ? 96 : 32); material.set(secret);
    if (password) {
      const p = await crypto.subtle.importKey("raw", enc.encode(password.normalize("NFKC")), "PBKDF2", false, ["deriveBits"]);
      material.set(new Uint8Array(await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-512", salt: enc.encode("foldlatch/1/link-password|" + id), iterations: 600000 }, p, 512)), 32);
    }
    const hk = b => crypto.subtle.importKey("raw", b, "HKDF", false, ["deriveKey", "deriveBits"]);
    const how = info => ({ name: "HKDF", hash: "SHA-512", salt: enc.encode(id), info: enc.encode("foldlatch/1/link-" + info) });
    // The access proof leaves out the password, so a wrong password shows up here and not at the server.
    const access = b64u(await crypto.subtle.deriveBits(how("access"), await hk(secret), 256));
    const commit = new Uint8Array(await crypto.subtle.deriveBits(how("commit"), await hk(material), 256));
    return { access, commit, content: await crypto.subtle.deriveKey(how("content"), await hk(material), { name: "AES-GCM", length: 256 }, false, ["decrypt"]) };
  }
  /** Part n of a share: nonce is n, and the id, position and count are authenticated, so parts can't be swapped or dropped. */
  function part(key, id, n, count, bytes, commit) {
    if (n === 0) { let d = 0; for (let i = 0; i < 32; i++) d |= bytes[i] ^ commit[i]; if (d !== 0) return Promise.reject(new Error("key")); bytes = bytes.subarray(32); }
    const iv = new Uint8Array(12); new DataView(iv.buffer).setUint32(8, n);
    return crypto.subtle.decrypt({ name: "AES-GCM", iv, additionalData: enc.encode(`foldlatch/1/link|${id}|${n}|${count}`) }, key, bytes);
  }
  /** Layout after decrypting: 4-byte length, a JSON list, then the files one after another. */
  function unpack(all) {
    const n = new DataView(all.buffer, all.byteOffset).getUint32(0), m = JSON.parse(dec.decode(all.subarray(4, 4 + n))); let at = 4 + n;
    const files = (m.files ?? []).map(f => { if (!Number.isSafeInteger(f.size) || f.size < 0 || at + f.size > all.byteLength) throw new Error("damaged"); const b = all.subarray(at, at + f.size); at += f.size; return { ...f, bytes: b }; });
    for (; at < all.byteLength; at++) if (all[at] !== 0) throw new Error("damaged"); // padding that hides the real size
    return { ...m, files };
  }
  globalThis.openShare = { keys, part, unpack, unb64 };
})();
