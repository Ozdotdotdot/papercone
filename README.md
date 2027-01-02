<img src="assets/icon.svg" width="48" height="48" alt="">

# Papercone

Music visualizers that look like cut paper, drawn by a native C renderer on a Raspberry Pi 4 with [moOde](https://moodeaudio.org).

![A dark room at night, a TV between two lit shelves with a speaker on each, playing Two Speakers](assets/room.webp)

Papercone was made for one dark room. The TV sits between two shelves, each with a speaker and a warm lamp, and the pictures are drawn to fit.

In **Two Speakers**, paper rings spread from where the real speakers stand, and each side follows its own speaker. When the speakers moved up onto shelves, the rings moved too:

![Before: rings start at the bottom corners of the TV, below the speakers. After: rings start level with the speakers on the shelves](assets/moved.jpg)

**Middle Shelf** draws the shelves that are missing between the two real ones. Every shader takes its colours from the album cover, so these four look different with each record:

![Two Speakers, Paper Dusk, Middle Shelf and Moonwake, each in the colours of a different album](assets/shaders.jpg)

## The renderer

The browser (WebGL) version was not good enough on the Pi, so one C file, `renderer/glviz.c`, now does the work.

- It reads the sound every 1.5 ms and picks up the newest audio right before each frame.
- It remembers the last 8 seconds, so a beat can start at a speaker and roll across the screen.
- Slow shaders draw a quarter of their pixels per frame, which keeps 1080p at about 60 frames a second.

The renderer was first written with Gemini 4 Neon. The ten shaders were written with Claude Opus 5.6, GPT-6.2 Astra, GPT-6.2 Sol and Muse Wonder.

## Try it

This has only run on one Pi 4 with moOde 10 and has never been tried on a fresh install. Turn on ALSA Loopback in moOde, keep X running (moOde's local display provides it), install the packages and deploy:

```sh
sudo apt install gcc rsync libsdl2-dev libgles-dev libasound2-dev python3-numpy python3-pil
./deploy.sh user@your-pi
```

It installs to `/opt/jukebox-shaders` and runs as the `moode` user.

## Details

See [docs/shaders.md](docs/shaders.md) for the full shader list, uniforms, room notes, brightness measurements, and preview and benchmark tools.

Similar projects: [projectM](https://github.com/projectM-visualizer/projectm), [glslViewer](https://github.com/patriciogonzalezvivo/glslViewer), [Vibe](https://www.linuxlinks.com/vibe-wayland-music-visualizer-shader-player/), [cava](https://github.com/karlstav/cava) and [GLava](https://github.com/jarcode-foss/glava).

[MIT License](LICENSE)
