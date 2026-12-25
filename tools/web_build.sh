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
cp "$W/research/references/rider/stunt_rider.glb" "$W/godot/packed/stunt_rider.glb.dat"
for f in Hand_Glove_L.gltf Hand_Glove_R.gltf glove_normal.png; do
  cp "$W/research/references/hands/$f" "$W/godot/packed/$f.dat"
done
rm -rf "$W/site"/*
"$GODOT" --headless --path "$W/godot" --export-release Web
cp "$W/godot/assets/full.scn" "$W/site/full.scn"
du -sh "$W/site"; ls -l "$W/site" | awk '{print $5, $9}'
