<img src="assets/icon.svg" width="64" height="64" alt="">

# Lowlight

Audio-reactive shaders for a dark room, running full screen at 1080p60 on a Raspberry Pi 4 with [moOde](https://moodeaudio.org).

![Paper Dusk, Skyspace, Tallow and Moonwake, captured on the Pi](assets/ambient.jpg)

## Shaders

| # | Title | Author | Notes |
|---|---|---|---|
| 1 | Bias Cut | GPT-6.2 Astra | Default |
| 2 | Bioluminescent Caustics | Gemini 4 Neon | |
| 3 | Prismatic Glass Tides | Muse Wonder | Calmed and dimmed to 60% |
| 4 | Lacuna | GPT-6.2 Astra | |
| 5 | Nacre Current | GPT-6.2 Sol | |
| 6 | Bathyal Opal | GPT-6.2 Astra | |
| 7 | Opalescent Veil | Muse Wonder | Calmed and dimmed to 68% |
| 8 | Nocturne Prism | Muse Wonder | Calmed and dimmed to 70% |
| 9 | Paper Dusk | Claude Opus 5.6 | Six sheets of cut paper; each rises with one part of the spectrum |
| 10 | Skyspace | Claude Opus 5.6 | Nested windows of light; bass outside, treble inside |
| 11 | Tallow | Claude Opus 5.6 | A wide lava lamp; each lump swells with one band |
| 12 | Moonwake | Claude Opus 5.6 | The moon's reflection is the spectrum |

The original versions are in the first commit.

## How it fits together

- `renderer/glviz.c`: the renderer. It captures audio from ALSA, runs the FFT, and draws with OpenGL ES 3.0. Written with Gemini 4 Neon.
- `server/server.py`: HTTP control on port 8090, album colours from the cover art, and the track name overlay. `index.html` is an older browser version that no longer works, because the server dropped its WebSocket.
- `bin/jukebox-viz`: `on`, `off`, `toggle`, `next`, `prev`, `select <id>`. Home Assistant calls this or the HTTP API.
- `bin/jukebox-cec`: HDMI-CEC control for the TV and Blu-ray player.

On the Pi everything lives in `/opt/jukebox-shaders`. The installed names still say "jukebox" because Home Assistant depends on them.

## Working on it

```sh
./deploy.sh                       # copy to the Pi, build there, restart
tools/bench.sh 22_tallow          # real frame rate on the Pi (shows on the TV)

# Preview on this machine, against a real track
uv run --with moderngl --with numpy --with pillow \
  tools/preview.py video shaders/22_tallow.glsl --track song.flac --out clip.mp4
```

`preview.py stats` measures brightness and flicker. Over 14 seconds of Frank Ocean's "Pink Matter", as percent of full white:

| | Mean | Brightest 1% | Pulse, before | Pulse, now |
|---|---|---|---|---|
| Bias Cut | 35 | 57 | 0.54 | unchanged |
| Prismatic Glass Tides | 30 | 43 | 2.66 | 0.27 |
| Opalescent Veil | 22 | 45 | 1.40 | 0.18 |
| Nocturne Prism | 20 | 47 | 1.12 | 0.17 |
| The four ambient shaders | 10 to 14 | 31 to 50 | | under 0.1 |

(The "before" figures for the Muse Wonder shaders come from a 12-second run of the same track.)

## Writing a shader

Add `shaders/NN_name.glsl`, with an optional `.vert` of the same name. Header comments:

- `// TITLE:` and `// AUTHOR:` appear in the overlay.
- `// RENDER_MODE: direct | cb2 | cb4` draws all, half or a quarter of the pixels each frame. `cb4` is right for anything slow.
- `// CALM` feeds the shader slower, softer versions of the fast signals below.

Uniforms:

- Fast, about 3 ms attack: `u_bass`, `u_mid`, `u_high`, `u_energy`, `u_beat`, `u_flux`
- Slow, about a second: `u_bands[2]` (eight bands as two vec4s, low to high), `u_level` (loudness), `u_flow` (a clock that slows down when the music does)
- `u_color1`, `u_color2` from the album cover; `u_audio`, a 64x2 texture of spectrum and waveform; `u_time`, `u_resolution`, `u_jitter`

The renderer holds at most 16 shaders.

## Similar projects

- [projectM](https://github.com/projectM-visualizer/projectm): the open-source Milkdrop. Huge preset library, much busier.
- [glslViewer](https://github.com/patriciogonzalezvivo/glslViewer): runs GLSL files from the console, including on a Pi.
- [Vibe](https://www.linuxlinks.com/vibe-wayland-music-visualizer-shader-player/): audio-reactive WGSL and GLSL shaders for Wayland desktops.
- [cava](https://github.com/karlstav/cava) and [GLava](https://github.com/jarcode-foss/glava): spectrum bars, on the terminal and the desktop.
