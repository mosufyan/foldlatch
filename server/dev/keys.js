// Makes the secrets for the owner's console. Run it once, on your own computer, and put each value where it says. Nothing is saved or sent.
const b64 = b => Buffer.from(b).toString("base64"), k = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
console.log("PLAN_KEY (server secret):\n" + b64(await crypto.subtle.exportKey("pkcs8", k.privateKey)));
console.log("\nFoldlatchPlanKey (Config/App-Info.plist, not a secret):\n" + b64(await crypto.subtle.exportKey("raw", k.publicKey)));
console.log("\nOWNER_SETUP (server secret, works once):\n" + Buffer.from(crypto.getRandomValues(new Uint8Array(24))).toString("base64url"));
