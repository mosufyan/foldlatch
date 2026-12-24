const code = location.hash.slice(1), go = document.getElementById("go");
history.replaceState(null, "", location.pathname); // so the key doesn't stay in the address bar or the history
if (/^[\w-]{107}$/.test(code)) { go.href = "foldlatch://invite#" + code; go.hidden = false; } else document.getElementById("bad").hidden = false;
