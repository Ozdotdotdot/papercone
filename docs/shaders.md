# Shaders and reference

Reference notes for [Papercone](../README.md).

## Shaders

| # | Title | Author | Notes |
|---|---|---|---|
| 1 | Two Speakers | Claude Opus 5.6 | Default. Paper rings spread from each speaker, following its own channel |
| 2 | Paper Dusk | Claude Opus 5.6 | Cut-paper hills and clouds; each hill rises with one part of the spectrum |
| 3 | Moonwake | Claude Opus 5.6 | Music drifts toward you as light on the water; a lantern on each shore follows its speaker |
| 4 | Mitosis | Claude Opus 5.6 | Cells of banded paper drift, touch and fuse; beats roll outward from each nucleus |
| 5 | Bias Cut | GPT-6.2 Astra | |
| 6 | Nacre Current | GPT-6.2 Sol | Music changes how fast it flows, never where it is |
| 7 | Bathyal Opal | GPT-6.2 Astra | |
| 8 | Opalescent Veil | Muse Wonder | Calmed and dimmed to 68% |
| 9 | Nocturne Prism | Muse Wonder | Calmed and dimmed to 70% |
| 10 | Middle Shelf | Claude Opus 5.6 | Fills in the shelves between the real ones: books, a plant and a row of paper cones. Sound travels from the outer cones to the middle |

Shaders play in filename order, and the first is the default. The renderer holds at most 16 shaders. Retired ones (Bioluminescent Caustics, Prismatic Glass Tides, Lacuna, Skyspace, Tallow) are in the git history.

## Around the renderer

- `server/server.py`: HTTP control on port 8090, four colours from the album cover (`GET /api/colors`), and the track name overlay. `server/index.html` is an older browser version that no longer works, because the server dropped its WebSocket.
- `bin/jukebox-viz`: `on`, `off`, `toggle`, `next`, `prev`, `select <id>`, `status`. Home Assistant calls this or the HTTP API. It expects the second HDMI port (`HDMI-2`) and falls back to 1080p.
- `bin/jukebox-cec`: HDMI-CEC control for one particular TV, receiver and Blu-ray player. Its addresses are specific to that setup.
- Deployment: `./deploy.sh` installs to `/opt/jukebox-shaders` and enables `systemd/jukebox-shaders.service` as the user `moode`. The installed names still say "jukebox" because Home Assistant depends on them.

## Preview and benchmark tools

```sh
./deploy.sh                       # copy to the Pi, build there, restart
tools/bench.sh 01_two_speakers    # real frame rate on the Pi (shows on the TV)

# Preview on this machine, against a real track (requires ffmpeg)
uv run --with moderngl --with numpy --with pillow \
  tools/preview.py video shaders/01_two_speakers.glsl --track song.flac --out clip.mp4
```

`tools/preview.py` also supports `still` (single PNG) and `stats` (brightness and flicker measurements).

## Brightness measurements

`preview.py stats` measures brightness and flicker as percent of full white (skipping the first 4 seconds of the clip). Measured on Kendrick Lamar's "King Kunta":

| Shader | Mean | Brightest 1% | Pulse |
|---|---|---|---|
| Two Speakers | 19 | 44 | 0.08 |
| Paper Dusk | 14 | 42 | 0.02 |
| Moonwake | 12 | 49 | 0.05 |
| Mitosis | 15 | 44 | 0.16 |
| Bias Cut | 36 | 60 | 0.94 |
| Nacre Current | 37 | 70 | 0.08 |
| Bathyal Opal | 18 | 73 | 1.08 |
| Opalescent Veil | 23 | 48 | 0.28 |
| Nocturne Prism | 20 | 49 | 0.27 |
| Middle Shelf | 12 | 41 | 0.09 |

## Writing a shader

Add `shaders/NN_name.glsl`, with an optional `.vert` of the same name.

### Header comments

- `// TITLE:` and `// AUTHOR:` appear in the overlay (read from the first 6 lines).
- `// RENDER_MODE: direct | cb2 | cb4` draws all, half or a quarter of the pixels each frame. `cb4` is right for anything slow.
- `// FIXED_COLORS` ignores the album cover and uses the default palette (must appear on its own line after line 1).
- `// CALM` feeds the shader slower, softer versions of the fast signals below (must appear on its own line after line 1).

### Uniforms

- Fast signals: `u_bass`, `u_mid`, `u_high`, `u_flux` (2.5 to 4 ms attack), `u_energy` (12 ms attack), `u_beat` (threshold pulse).
- Slow signals (about a second): `u_bands[2]` (eight bands as two `vec4`s, low to high), `u_level` (loudness), `u_flow` (a clock that slows down when the music does).
- Sound with a memory: `texture(u_history, vec2(u_head - seconds_ago / 8.0, 0.5))` gives left, right, bass and treble for any moment in the last 8 seconds, so sound can travel across the picture.
- Colours, textures and screen: `u_color1` to `u_color4` from the album cover, most characteristic first; `u_audio`, a 64x2 texture of spectrum and waveform; `u_sincos`, a 1024x1 sin/cos lookup texture; `u_time`, `u_resolution`, `u_jitter`.

Drive speed with the music rather than position. Adding a beat directly to a phase makes the whole picture lurch and snap back.

## Designing for the room

The TV sits between two shelves, each with a speaker and a warm lamp, above a rust, ochre and cream rug. Beside those lamps a TV looks very blue: terracotta reads as pink, and cream as cold white. So light tones should be a deep amber (`LAMP` in `shaders/01_two_speakers.vert`), which looks like lamplight from the sofa. When a cover is black and white, the palette falls back to the rug's colours (`DEFAULT_COLORS` in `server/server.py` and `DEFAULT_PALETTE` in `renderer/glviz.c`).

Two Speakers draws its rings from where the speakers really stand, just outside the screen. If yours are elsewhere, change `LEFT` and `RIGHT` in `shaders/01_two_speakers.glsl`. Middle Shelf lines its shelves up with the real ones: `UPPER` and `LOWER` in `shaders/10_middle_shelf.glsl`.
