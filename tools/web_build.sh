#!/bin/bash
# Builds the browser version into site/. After a change to the bike, run godot/web/bake.gd first.
set -euo pipefail
W="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-$HOME/Applications/Godot.app/Contents/MacOS/Godot}"
(
  cd "$W/godot/bridge"
  source "$HOME/.emsdk/emsdk_env.sh" >/dev/null 2>&1
  PATH="$(dirname "$(rustup which --toolchain nightly rustc)"):$PATH" GODOT4_BIN="$GODOT" \
    cargo build --release -Zbuild-std=std,panic_abort --target wasm32-unknown-emscripten
)
# the rider and gloves, which the Mac version reads from research/; renamed so that they are packed as they are
rm -rf "$W/godot/packed"
mkdir -p "$W/godot/packed" "$W/site"
python3 -I "$W/tools/shrink_glb.py" "$W/research/references/rider/stunt_rider.glb" "$W/godot/packed/stunt_rider.glb.dat"
for f in Hand_Glove_L.gltf Hand_Glove_R.gltf glove_normal.png; do
  cp "$W/research/references/hands/$f" "$W/godot/packed/$f.dat"
done
rm -rf "$W/site"/*
"$GODOT" --headless --path "$W/godot" --export-release Web
cp "$W/godot/assets/full.scn" "$W/site/full.scn"
# the loading screen and the phone manners go in the page's head
python3 -I -c 'import sys; page, extra = sys.argv[1:]; html = open(page).read(); assert "</head>" in html; open(page, "w").write(html.replace("</head>", open(extra).read() + "</head>", 1))' "$W/site/index.html" "$W/godot/web/page.html"
du -sh "$W/site"; ls -l "$W/site" | awk '{print $5, $9}'
