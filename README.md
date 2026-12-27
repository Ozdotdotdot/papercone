<img src="assets/icon.svg" width="64" height="64" alt="">

# Lowlight

Audio-reactive shaders for a dark room, running full screen at 1080p60 on a Raspberry Pi 4 with [moOde](https://moodeaudio.org).

![Two Speakers, Tallow, Moonwake and Paper Dusk, captured on the Pi](assets/ambient.jpg)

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
| 9 | Paper Dusk | Claude Opus 5.6 | Six sheets of cut paper; each rises with one part of the spectrum. Keeps its own colours |
| 10 | Two Speakers | Claude Opus 5.6 | Paper rings spread from each speaker, following its own channel |
| 11 | Tallow | Claude Opus 5.6 | A layered paper lava lamp; beats push outward from the heart of the wax |
| 12 | Moonwake | Claude Opus 5.6 | Music drifts toward you as light on the water; a lantern on each shore follows its speaker |

The original versions are in the first commit.

## How it fits together

- `renderer/glviz.c`: the renderer. It captures audio from ALSA, runs the FFT, and draws with OpenGL ES 3.0. Written with Gemini 4 Neon.
- `server/server.py`: HTTP control on port 8090, four album colours from the cover art (`GET /api/colors`), and the track name overlay. `index.html` is an older browser version that no longer works, because the server dropped its WebSocket.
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
| Paper Dusk, Two Speakers, Tallow, Moonwake | 11 to 19 | 40 to 49 | | under 0.2 |

(The "before" figures for the Muse Wonder shaders come from a 12-second run of the same track.)

## Writing a shader

Add `shaders/NN_name.glsl`, with an optional `.vert` of the same name. Header comments:

- `// TITLE:` and `// AUTHOR:` appear in the overlay.
- `// RENDER_MODE: direct | cb2 | cb4` draws all, half or a quarter of the pixels each frame. `cb4` is right for anything slow.
- `// FIXED_COLORS` ignores the album cover and uses the default palette.
- `// CALM` feeds the shader slower, softer versions of the fast signals below.

Uniforms:

- Fast, about 3 ms attack: `u_bass`, `u_mid`, `u_high`, `u_energy`, `u_beat`, `u_flux`
- Slow, about a second: `u_bands[2]` (eight bands as two vec4s, low to high), `u_level` (loudness), `u_flow` (a clock that slows down when the music does)
- Sound with a memory: `texture(u_history, vec2(u_head - seconds_ago / 8.0, 0.5))` gives left, right, bass and treble for any moment in the last 8 seconds, so sound can travel across the picture
- `u_color1` to `u_color4` from the album cover, most characteristic first; `u_audio`, a 64x2 texture of spectrum and waveform; `u_time`, `u_resolution`, `u_jitter`

The renderer holds at most 16 shaders.

## Designing for the room

The TV sits between two warm lamps and two speakers, above a rust, ochre and cream rug. Beside those lamps a TV looks very blue: terracotta reads as pink, and cream as cold white. So light tones should be a deep amber (`LAMP` in `22_tallow.vert`), which looks like lamplight from the sofa. When a cover is black and white, the palette falls back to the rug's colours.

## Similar projects

- [projectM](https://github.com/projectM-visualizer/projectm): the open-source Milkdrop. Huge preset library, much busier.
- [glslViewer](https://github.com/patriciogonzalezvivo/glslViewer): runs GLSL files from the console, including on a Pi.
- [Vibe](https://www.linuxlinks.com/vibe-wayland-music-visualizer-shader-player/): audio-reactive WGSL and GLSL shaders for Wayland desktops.
- [cava](https://github.com/karlstav/cava) and [GLava](https://github.com/jarcode-foss/glava): spectrum bars, on the terminal and the desktop.
