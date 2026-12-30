<div align="center">

<img src="assets/icon.svg" width="104" alt="Subnautica 2 Accelerator icon">

# Subnautica 2 Accelerator

**Subnautica 2 on a Mac in CrossOver: High settings at 60 FPS with 26% less power, or at 83 FPS instead of 47.**

![macOS 26](https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon-06213f?logo=apple&logoColor=white)
![CrossOver 26](https://img.shields.io/badge/CrossOver-26%2B-1c86c4)
![Game 0.2.0.2](https://img.shields.io/badge/game-0.2.0.2-f07b2c)
![License MIT](https://img.shields.io/badge/license-MIT-ffd58a)

</div>

One script turns on MetalFX upscaling and frame generation, which the game cannot see on a Mac by default, and trims five effects that cost more than they show. It changes settings only. Game files and saves are not touched.

## Results

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/results-dark.svg">
  <img src="assets/results-light.svg" alt="FPS shown and chip power. Medium stock 59 FPS, 32.2 W. High stock 47 FPS, 29.8 W. High smooth 83 FPS, 29.8 W. High quiet 60 FPS, 22.2 W.">
</picture>

What each step adds:

| High settings | FPS shown | FPS rendered | GPU time per rendered frame | Chip power |
|---|---:|---:|---:|---:|
| Stock (TSR, dynamic resolution) | 47 | 47 | 20.2 ms | 29.8 W |
| + MetalFX upscaling | 43 | 43 | 22.7 ms | 27.5 W |
| + engine settings | 47 | 47 | 21.0 ms | 28.3 W |
| + frame generation = **`smooth`** | **83** | 42 | 23.6 ms | 29.8 W |
| + 30 FPS limit before generation = **`quiet`** | **60** | 30 | 24.2 ms | **22.2 W** |

MacBook Pro M4 Pro (16 GPU cores), 1512×982, CrossOver 26.1, macOS 26.6. One spot on a shallow reef by day, loaded from the same save for every run; one run each, median values. Other places and Macs will give other numbers.

**The cost.** Generated frames make motion smoother, but the game still reacts at the rendered rate. `quiet` responds like a 30 FPS game or slightly later, because the interpolator has to wait for the next frame. If that bothers you, use `smooth`.

## Install

You need a Mac with Apple Silicon, macOS 26, [CrossOver](https://www.codeweavers.com/crossover) 26 and the game installed through Steam in a CrossOver bottle and started at least once. Close the game, then:

```sh
git clone https://github.com/LuminiteTime/subnautica2-accelerator.git
cd subnautica2-accelerator
./accelerator.command
```

Then start the game as usual. You can also double-click `accelerator.command` in Finder.

| Command | |
|---|---|
| `./accelerator.command` | `quiet`: 60 FPS, least power and heat |
| `./accelerator.command smooth` | `smooth`: highest FPS, no limit |
| `./accelerator.command status` | is it on, has anything reset it |
| `./accelerator.command off` | put the previous settings back |

**After a game update or a change in the bottle** run it again. It restores only what was reset.

## How it works

```mermaid
flowchart LR
  G["Subnautica 2<br>Unreal Engine 5.7, D3D12"] -->|"30–42 frames/s<br>877×570"| D["D3DMetal<br>D3D12 → Metal"]
  D -->|DLSS calls| U["MetalFX<br>temporal upscaler"]
  U -->|1512×982| I["MetalFX<br>frame interpolator"]
  D -->|DLSS-G calls| I
  I -->|"60–83 frames/s"| S[Screen]
```

**1. The game gets an "NVIDIA" GPU.** CrossOver runs the game through Apple's D3DMetal, which can answer DLSS calls with MetalFX, but the switch is off by default. With `D3DM_ENABLE_METALFX=1` the game sees an NVIDIA card and offers DLSS and frame generation. Nothing from NVIDIA runs: Apple's scaler and interpolator do the work.

**2. Upscaling is the entry ticket, not the gain.** The game renders 58% of each side and MetalFX rebuilds the full picture from several past frames. Against stock this is not faster, because stock already lowers its resolution on the fly (50–75% of each side). And most of the frame here does not depend on resolution: shadow maps, the Lumen scene and geometry culling cost the same at any size. In a separate test half the pixels saved only 4.5 of 23 ms.

**3. Frame generation is the gain.** The interpolator builds an in-between frame from two finished ones and their motion vectors. That frame skips shadows, Lumen, Nanite, and all the CPU work of the game, which runs through Rosetta. It costs about 2–3 ms of GPU time instead of 21.

**4. The limit turns speed into less heat.** At 30 rendered frames the GPU works 24 ms of every 33 and rests for the remainder.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/timeline-dark.svg">
  <img src="assets/timeline-light.svg" alt="GPU work over 100 ms. Stock: rendered frames back to back. Smooth: each rendered frame is followed by a short generated one. Quiet: the same, then 9 ms of rest.">
</picture>

**5. Five effects are cheaper than on High.** Together they save 1.7 ms per frame.

| Setting in `Engine.ini` | High | Here | What it does |
|---|---:|---:|---|
| `r.VolumetricCloud.ViewRaySampleMaxCount` | 256 | 64 | Steps of each ray through the clouds. They are computed even when you are under water. |
| `r.Shadow.Virtual.Clipmap.FirstLevel` | 8 | 9 | Drops the finest level of sun shadows, so fewer shadow pages are drawn. Shadows were the largest single cost, about 4 ms. |
| `r.VolumetricFog.GridPixelSize` | 16 | 24 | Coarser grid for lit water haze: 2.25 times fewer cells, and haze has no sharp edges to lose. |
| `r.Water.WaterMesh.TessFactorBias` | 0 | −1 | Fewer triangles on the water surface. |
| `r.Lumen.Reflections.DownsampleFactor` | 1 | 2 | Reflection rays for every second pixel per side, the denoiser fills the rest. |

`r.WarnOfBadDrivers=0` hides a false "old driver" window that would block the start.

<details>
<summary>Everything the script writes</summary>

| Where | What |
|---|---|
| `cxbottle.conf` | `D3DM_ENABLE_METALFX=1`, `DXMT_ENABLE_NVEXT=1` (the DLSS switch of CrossOver) |
| Bottle registry | `NGXPath` in `HKLM\System\CurrentControlSet\Services\nvlddmkm\NGXCore`: where the game looks for the DLSS library |
| `GameUserSettings.ini` | High for all 12 quality groups, DLSS at 58%, frame generation, Reflex (frame generation needs it), dynamic resolution off, frame limit 30 or none |
| `Engine.ini` | The six lines above. The file is read-only, because the game deletes a writable one at every start |

</details>

## What keeps it safe

- Changes are made on copies and checked. Only then are the files replaced, and a failed write is rolled back.
- If an update removes a setting, or the bottle uses other graphics, or another game is running, the script says so and changes nothing.
- The originals are kept in `~/Library/Application Support/Subnautica 2 Accelerator`. `off` returns only the lines the script changed, so your later changes stay.
- `tests/test.sh` checks all this on a fake bottle.

**Other games in the bottle.** The DLSS switch works for the whole bottle, CrossOver has no such switch per game. Other D3DMetal games there will see an NVIDIA GPU too and may offer DLSS. Their files are not changed. If one of them misbehaves, run `off` or keep it in another bottle.

**Not tested:** other Macs, external displays, multiplayer, and a real game update.
