#!/bin/bash
# Every check, in one go: physics, the game without a screen, the web build, then that build in a browser.
#   tools/test.sh          all of it (needs the private assets, Godot, Rust, Emscripten and Google Chrome)
#   tools/test.sh --quick  leaves out the web build and the browser
# Exits non-zero if anything failed. Logs are in test-results/.
set -uo pipefail
W="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-$HOME/Applications/Godot.app/Contents/MacOS/Godot}"
[ -d /opt/homebrew/opt/rustup/bin ] && PATH="/opt/homebrew/opt/rustup/bin:$PATH"
OUT="$W/test-results"
rm -rf "$OUT"
mkdir -p "$OUT"
failed=0

step() {  # name, seconds allowed, command...
  local name="$1" limit="$2" began=$SECONDS
  shift 2
  # a script that fails to compile can still exit 0, so the log is read too
  if perl -e 'alarm shift; exec @ARGV' "$limit" "$@" >"$OUT/$name.log" 2>&1 && ! grep -q "SCRIPT ERROR" "$OUT/$name.log"; then
    echo "pass  $name  ($((SECONDS - began))s)"
  else
    echo "FAIL  $name  ($((SECONDS - began))s)  $OUT/$name.log"
    grep -E "FAIL|SCRIPT ERROR|^error|panicked" "$OUT/$name.log" | head -8 | sed 's/^/        /'
    failed=1
    return 1
  fi
}
game() {  # name, seconds allowed, script, arguments...
  local name="$1" limit="$2" script="$3"
  shift 3
  step "$name" "$limit" "$GODOT" --headless --fixed-fps 60 --path "$W/godot" -s "$script" "$@"
}

step physics 600 cargo test --release --manifest-path "$W/sim/Cargo.toml"
game parts 200 check.gd
game ride 200 check_ride.gd
game sound 200 check_sound.gd
game touch 200 check_touch.gd -- --touch
game assist 400 check_assist.gd
game handling 900 check_handling.gd -- --touch
if [ "${1:-}" != "--quick" ]; then
  if step build 900 bash "$W/tools/web_build.sh"; then
    step browser 400 node "$W/tools/e2e.js"
    grep -E "^  (ok|FAIL)" "$OUT/browser.log" | sed 's/^/      /'
  fi
fi
[ $failed = 0 ] && echo "ALL PASSED" || echo "SOMETHING FAILED"
exit $failed
