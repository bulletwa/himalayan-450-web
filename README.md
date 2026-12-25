# Himalayan 450 Web

Browser-based 3D motorcycle simulator and digital twin powered by a custom **Rust** physics engine compiled to WebAssembly and rendered with **Godot 4.7**.

**[Live Demo → bulletwa.github.io/himalayan-450-web](https://bulletwa.github.io/himalayan-450-web/)**

## Features

- **Real-time multibody physics (`sim/`)** — Engine, cylinder, powertrain, clutch, suspension, tyres, rider model, and terrain written in pure Rust (`nalgebra`, `toml`) with no engine dependencies.
- **6-speed gearbox & rider aids** — One-down, five-up shift pattern with neutral, 0.2 s gear changes, automatic clutch and anti-stall starter, return to 1st at a stop, switchable rear ABS, ECO / Performance ride modes, and 6 rear preload notches.
- **Live telemetry & HUD** — Speed, gear, RPM, torque, lean/steer angles, handlebar torque, suspension travel, chain force, temperatures, oil pressure, battery voltage, manifold pressure, spark timing, fuel consumption, and rolling graphs.
- **Interactive Garage mode** — Full-detail inspection mode (lazy-loaded on demand from `full.scn`) with parts list, part lookup & pricing, exploded view, cutaway toggle, running engine preview, system filtering, and stress visualisation.
- **WebGL2 browser build** — Single-threaded dynamic-link Emscripten build (`web_dlink_nothreads_release`), so no cross-origin isolation (`SharedArrayBuffer`) headers are required.

## Controls

### Ride mode

| Key / Input | Action |
|---|---|
| `W` | Throttle |
| `Space` | Front brake |
| `S` / `Down` | Rear brake |
| `A` / `D` or `Left` / `Right` | Steer |
| `Q` / `E` | Shift down / up |
| `N` | Neutral |
| `F` | Hold clutch |
| `C` | Toggle auto shift |
| `B` | Toggle rear ABS |
| `M` | Toggle ECO / Performance mode |
| `1`–`6` | Rear preload notch (restarts) |
| `V` | Cycle camera view (it starts from the rider's eyes) |
| Drag / Scroll / `Z` | Look / zoom / reset view |
| `H` | Show / hide rider |
| `R` | Restart |
| `G` | Open Garage |

Gamepad support is included (left stick steer, RT throttle, LT front brake, A rear brake, B clutch, LB/RB shift, X neutral, Start restart).

`T` shows telemetry, `?` opens an on-screen key guide, and the **Menu** button holds the same actions.

### On a phone

Hold it sideways. The bike follows the road by itself; the **arrows** under your left thumb move it across, and you hold **GAS** or **BRAKE** with your right. To ride off the road, turn **Steering assist** off in the menu. Gear buttons appear when auto shift is off.

On Android the first tap fills the screen. On an iPhone, use **Share > Add to Home Screen** for full screen. Add `?perf=1` to the address to see frame rate and frame time.

### Garage mode

| Key / Input | Action |
|---|---|
| Drag / Right-drag / Scroll | Orbit / pan / zoom |
| Click / Double-click | Select / centre on part |
| `L` | Toggle parts list |
| `X` | Toggle exploded view |
| `K` | Toggle cutaway |
| `T` | Toggle engine turning |
| `N` | Toggle loose / placeholder parts |
| `F` | Toggle stress overlay |
| `[` / `]` | Cycle system filter |
| `Z` | Reset view |
| `G` | Return to Ride mode |

## Repository Structure

| Path | Description |
|---|---|
| `sim/` | Pure-Rust physics engine, examples (`dyno`, `calibrate`, `validate`, `ride_report`, etc.), and integration tests |
| `params/` | Single-source-of-truth TOML parameter files with provenance tags (see [params/README.md](params/README.md)) |
| `godot/` | Godot 4.7 project: rendering, HUD, round cluster, rider/hands animation, scenery, mirrors, and garage viewer |
| `godot/bridge/` | Rust `gdext` (`godot` 0.5.5) GDExtension crate bridging `sim/` into Godot for macOS and `wasm32-unknown-emscripten` |
| `godot/web/bake.gd` | Bakes `light.scn` (for riding) and `full.scn` (for the garage) from the assembled bike |
| `physics-test/` | Minimal Godot project for isolated physics testing |
| `research/` | Supporting price reference table (`prices.csv`); external references are gitignored |
| `tools/` | Helper scripts (`web_build.sh`, `maker_model.py`) |

## Running Tests

```bash
npm test              # everything: physics, the game without a screen, the web build, then that build in a browser
tools/test.sh --quick # without the build and the browser
```

It needs the private assets, so it runs on your own machine. The handling check (`godot/check_handling.gd`)
drives the real game with key and touch events from walking pace to 110 km/h and fails if the bike barely
turns, leans against the arrow, crashes or does not come back to the road. `tools/e2e.js` then steers the
built site in Chrome on an emulated phone. Logs and screenshots land in `test-results/`.

## Building the Web Version

Requires:
- **Godot 4.7** (default path: `~/Applications/Godot.app/Contents/MacOS/Godot`, override with `GODOT`)
- **Emscripten SDK 4.0.20** at `~/.emsdk`
- **Rust nightly** with the `wasm32-unknown-emscripten` target and `rust-src`
- Local untracked assets and export template (`godot/assets/`, `research/references/`, `templates/web_dlink_nothreads_release.zip`)

Build into `site/`:

```bash
# Re-bake light.scn and full.scn after bike geometry/material changes
godot --path godot --script web/bake.gd

# Compile the WASM GDExtension bridge and export to site/
./tools/web_build.sh
```

> **Note:** Build outputs (`site/`), downloaded assets, export templates, and reference files are intentionally excluded via `.gitignore`.

## Deployment

The live site is served via **GitHub Pages** from the orphan `gh-pages` branch, keeping compiled binaries out of `main`:

- `index.html`, `index.js`, `index.wasm`, `index.side.wasm`, `himalayan_godot.wasm`, `index.pck`, audio worklets, icons, and `.nojekyll`
- `full.scn` (58.4 MiB) sits beside `index.html` and is fetched on demand the first time Garage mode is opened
