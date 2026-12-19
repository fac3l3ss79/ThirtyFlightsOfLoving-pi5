# Thirty Flights of Loving — Raspberry Pi 5 port

A standalone build script for **Thirty Flights of Loving** on Raspberry Pi 5 running **Raspberry Pi OS Bookworm (64-bit / ARM64)**. It builds the original KMQuake2-derived engine and its TFOL-specific game module natively, with SDL2, desktop OpenGL and working audio. No Box64, Wine or x86 emulation is required.

The build script includes both the ARM64 portability fixes and the SDL2 audio fixes. Separate patch downloads are not needed.

## Status

- ARM64 engine and game module compiled and linked using Debian Bookworm GCC 12.
- ARM64 game module loading verified; SDL2 audio backend passed repeated initialisation and shutdown tests in ARM64 emulation.
- Tested by the port maintainer on a physical Raspberry Pi 5 with Raspberry Pi OS Bookworm: the updated executable launches and audio works using the default SDL2 backend, without extra environment variables.
- Full playthrough and every graphics/audio configuration have not been comprehensively tested.

## Requirements

A Raspberry Pi 5 with the 64-bit Bookworm desktop operating system and a legitimately acquired copy of the game. The commercial game data is not included in this repository.

Install the build dependencies:

```bash
sudo apt update
sudo apt install -y build-essential gcc-12 git rsync file \
  libsdl2-dev libgl-dev libglu1-mesa-dev libpng-dev libjpeg62-turbo-dev \
  libvorbis-dev libogg-dev zlib1g-dev mesa-utils
```

## Build and install

Clone this repository:

```bash
git clone https://github.com/fac3l3ss79/ThirtyFlightsOfLoving-pi5.git
cd ThirtyFlightsOfLoving-pi5
```

Build and copy your existing game's assets by passing its installation directory (the directory containing `baseq2/`):

```bash
bash build-tfol-rpi5.sh "/path/to/Thirty Flights of Loving"
```

Alternatively, build without copying assets:

```bash
bash build-tfol-rpi5.sh
```

By default, the script downloads the upstream source into `~/src/thirtyflightsofloving-rpi5/` and installs to `~/Jogos/ThirtyFlightsOfLoving-arm64/`. If you omit the original game directory, copy its `baseq2/` data into the new installation manually, retaining the newly compiled ARM64 game module. Do not copy bundled x86 libraries or replace the ARM64 game module.

The script pins the upstream source revision for reproducibility, applies its two embedded patches, builds both components, checks their architecture and copies the native binaries. It supports repeat runs and also upgrades the source checkout from the earlier ARM64-only patch.

The original game directory is not modified. When copying assets, existing files in the new installation are preserved; the new engine and game module are updated on rebuild.

### Optional build configuration

| Variable | Default |
| --- | --- |
| `TFOL_SOURCE_DIR` | `$HOME/src/thirtyflightsofloving-rpi5` |
| `TFOL_INSTALL_DIR` | `$HOME/Jogos/ThirtyFlightsOfLoving-arm64` |
| `JOBS` | Number of CPU cores |
| `CC` | `gcc-12` |
| `ARM64_CFLAGS` | `-mcpu=cortex-a76` |

For example, to use a different installation directory:

```bash
TFOL_INSTALL_DIR="$HOME/Games/TFOL" bash build-tfol-rpi5.sh "/path/to/game"
```

## Run

```bash
cd ~/Jogos/ThirtyFlightsOfLoving-arm64
./tfol
```

The generated `run.sh` launcher is also available and accepts optional command-line arguments.

The installation layout is:

```text
ThirtyFlightsOfLoving-arm64/
├── tfol
├── run.sh
└── baseq2/
    ├── kmq2gameaarch64.so
    └── original game data
```

## What's changed

- Native AArch64 architecture support, including architecture-correct game module naming and loading.
- ARM64-safe C sound mixing instead of x86 assembly, with Cortex-A76 optimisations.
- Compatibility fixes for GCC 12, signed-char behaviour and legacy aliasing.
- Desktop OpenGL 2.1 context setup and improved SDL window/context error handling.
- Corrected texture-coordinate and particle array indexing, network-address copying and media callback types.
- Separate ARM64 save directory.
- Reworked SDL2 audio backend: the game thread owns the mixer, while SDL consumes a locked, power-of-two DMA ring buffer. This avoids starting the mixer before initialisation and eliminates concurrent mixer access.
- Safe audio device setup, shutdown and restart handling; support for 44.1 kHz and 48 kHz audio.

## Display and performance

To start in a 1280 × 720 window:

```bash
./tfol +set vid_fullscreen 0 +set r_mode 17
```

If needed, check the desktop OpenGL renderer with `glxinfo -B`. On Raspberry Pi 5, hardware acceleration should use V3D rather than llvmpipe. Fullscreen uses the desktop resolution; a lower windowed resolution can help performance.

## Troubleshooting

Build logs are written to `build-engine-rpi5.log` and `build-game-rpi5.log` inside the source checkout.

Both `tfol` and `baseq2/kmq2gameaarch64.so` should report ELF 64-bit, ARM aarch64 when checked with `file`. If the game reports missing data, confirm the original game assets were copied into `baseq2/`.

## Upstream and licence

This is an unofficial build/port of the publicly released [Blendo Games source code](https://github.com/blendogames/thirtyflightsofloving), based on upstream commit [245e73bb183396319d75d4ca79e4421670a73be3](https://github.com/blendogames/thirtyflightsofloving/commit/245e73bb183396319d75d4ca79e4421670a73be3). The engine and game source are distributed under their original GNU GPL terms; the embedded source changes are provided under the corresponding GPL terms.

Credits to Blendo Games (Brendon Chung), id Software, Knightmare, the Lazarus authors and Ethan Lee for their original work. No proprietary game assets are distributed here.
