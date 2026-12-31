<img src="assets/icon.svg" width="64" height="64" alt="">

# Papercone

Music visualizers that look like cut paper, made for a dark room. They take their colours from the album cover, follow the left and right speakers separately, and run full screen at 1080p60 on a Raspberry Pi 4 with [moOde](https://moodeaudio.org).

![Two Speakers, Paper Dusk, Moonwake and Mitosis, captured on the Pi](assets/ambient.jpg)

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

Shaders play in filename order, and the first is the default. Retired ones (Bioluminescent Caustics, Prismatic Glass Tides, Lacuna, Skyspace, Tallow) are in the git history.

## The renderer

`renderer/glviz.c` is one C file that captures audio, analyses it and draws. It was first written with Gemini 4 Neon.

- **Fast.** It reads ALSA directly in 1.5 ms steps on its own thread, and picks up the newest audio just before drawing each frame.
- **Stereo.** Shaders get the left and right channels separately, so a picture can follow the speakers on either side of it.
- **Remembers.** Shaders can look up any moment in the last 8 seconds. That is how a beat can start at a speaker and roll across the screen.
- **Cheap enough for a Pi 4.** Slow shaders can draw a quarter of their pixels each frame and still fill 1080p at 60 frames a second.

Around it:

- `server/server.py`: HTTP control on port 8090, four colours from the album cover (`GET /api/colors`), and the track name overlay. `index.html` is an older browser version that no longer works, because the server dropped its WebSocket.
- `bin/jukebox-viz`: `on`, `off`, `toggle`, `next`, `prev`, `select <id>`. Home Assistant calls this or the HTTP API.
- `bin/jukebox-cec`: HDMI-CEC control for one particular TV, receiver and Blu-ray player. Its addresses are specific to that setup.

## Setup

This was built for one Raspberry Pi 4 running moOde 10, and has not been tried on a fresh install. You need:

- ALSA Loopback turned on in moOde, which is where the audio comes from
- `sudo apt install gcc rsync libsdl2-dev libgles-dev libasound2-dev python3-numpy python3-pil`
- A display already running X, which moOde's local display provides. `jukebox-viz` expects the second HDMI port and falls back to 1080p

Then run `./deploy.sh user@your-pi`. It installs to `/opt/jukebox-shaders`; the installed names still say "jukebox" because Home Assistant depends on them. The service runs as the user `moode`.

## Working on it

```sh
./deploy.sh                       # copy to the Pi, build there, restart
tools/bench.sh 01_two_speakers    # real frame rate on the Pi (shows on the TV)

# Preview on this machine, against a real track
uv run --with moderngl --with numpy --with pillow \
  tools/preview.py video shaders/01_two_speakers.glsl --track song.flac --out clip.mp4
```

`preview.py stats` measures brightness and flicker. Over 14 seconds of Kendrick Lamar's "King Kunta", as percent of full white:

| | Mean | Brightest 1% | Pulse |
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

Drive speed with the music, not position: adding a beat to a phase makes the whole picture lurch and snap back.

The renderer holds at most 16 shaders.

## Designing for the room

The TV sits between two shelves, each with a speaker and a warm lamp, above a rust, ochre and cream rug. Beside those lamps a TV looks very blue: terracotta reads as pink, and cream as cold white. So light tones should be a deep amber (`LAMP` in `01_two_speakers.vert`), which looks like lamplight from the sofa. When a cover is black and white, the palette falls back to the rug's colours.

Two Speakers draws its rings from where the speakers really stand, just outside the screen. If yours are elsewhere, change `LEFT` and `RIGHT` in `01_two_speakers.glsl`. Middle Shelf lines its shelves up with the real ones: `UPPER` and `LOWER` in `10_middle_shelf.glsl`.

## Similar projects

- [projectM](https://github.com/projectM-visualizer/projectm): the open-source Milkdrop. Huge preset library, much busier.
- [glslViewer](https://github.com/patriciogonzalezvivo/glslViewer): runs GLSL files from the console, including on a Pi.
- [Vibe](https://www.linuxlinks.com/vibe-wayland-music-visualizer-shader-player/): audio-reactive WGSL and GLSL shaders for Wayland desktops.
- [cava](https://github.com/karlstav/cava) and [GLava](https://github.com/jarcode-foss/glava): spectrum bars, on the terminal and the desktop.

## License

[MIT](LICENSE)
