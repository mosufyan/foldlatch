#!/bin/zsh
# Puts the Guide's films inside the app, so the Guide plays the same recordings of the real app as the website and fetches nothing.
# Light films come from website/media, dark ones from website/media/dark. Run after scripts/film.sh.
cd "$(dirname "$0")/.." || exit 1
python3 - <<'P'
import json, os, re, shutil
ids = re.findall(r'\.init\(id: "([a-z]+)", title:', open("Foldlatch/UI/GuideView.swift").read())
drawn = {"camera"}  # the simulator has no camera to film, so this page keeps its drawn demo
out = "Foldlatch/Films"; shutil.rmtree(out, ignore_errors=True); os.makedirs(out)
steps, missing = {}, []
for folder, tail in (("website/media", ""), ("website/media/dark", "-dark")):
    noted = json.load(open(folder + "/steps.json")) if os.path.exists(folder + "/steps.json") else {}
    for i in ids:
        if i in drawn: continue
        f = f"{folder}/{i}{tail}.mp4"
        if not os.path.exists(f): missing.append(f); continue
        shutil.copy(f, f"{out}/guide-{i}{tail}.mp4")
        if noted.get(i + tail): steps[i + tail] = noted[i + tail]
json.dump(steps, open(out + "/guide-steps.json", "w"), sort_keys=True)
size = sum(os.path.getsize(os.path.join(out, f)) for f in os.listdir(out))
print(f"{len(os.listdir(out)) - 1} films, {size / 1e6:.1f} MB, steps noted for {len(steps)}"); print("missing:", " ".join(missing) or "none")
P
