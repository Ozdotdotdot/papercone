#!/usr/bin/env python3
"""Render a shader offline against a real track, without touching the Pi.

    uv run --with moderngl --with numpy --with pillow tools/preview.py stats shaders/*.glsl --track song.flac
    ... preview.py still shaders/20_paper_dusk.glsl --track song.flac --out still.png
    ... preview.py video shaders/20_paper_dusk.glsl --track song.flac --out clip.mp4

`stats` reports brightness as percent of full white (gamma-encoded, as sent to the TV):
  mean    average over the clip, roughly how much the TV lights the room
  p99     the brightest 1% of pixels, roughly how much it glares
  pulse   average change in whole-screen brightness between frames 1/15 s apart
  motion  average change per pixel between those frames
The audio analysis is a port of audio_thread_fn and slow_update in renderer/glviz.c. Keep them in step.
"""
import argparse, io, math, os, subprocess, sys
from pathlib import Path

import moderngl
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "server"))
from server import DEFAULT_COLORS, palette_from_image

SR, N, FPS, SUB = 44100, 512, 60, 3
HOP = SR // (FPS * SUB)
VERT = "#version 300 es\nin vec2 a_pos;\nvoid main() { gl_Position = vec4(a_pos, 0.0, 1.0); }\n"


def decode(track, start, secs):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", str(start), "-t", str(secs), "-i", track,
                          "-ac", "2", "-ar", str(SR), "-f", "f32le", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.float32).reshape(-1, 2)


def cover_palette(track):
    """The colours the Pi would use for this track."""
    art = subprocess.run(["ffmpeg", "-v", "quiet", "-i", track, "-an", "-frames:v", "1", "-f", "image2pipe",
                          "-c:v", "png", "-"], capture_output=True).stdout
    colors = palette_from_image(Image.open(io.BytesIO(art)).convert("RGB")) if art else None
    return [tuple(c) for c in (colors or DEFAULT_COLORS).values()]


def channel_levels(stereo):
    """RMS above 250 Hz for each channel and hop, with the renderer's envelope."""
    out = np.zeros((len(stereo) // HOP, 2))
    for c in range(2):
        lp, env = 0.0, 0.0
        for i in range(len(out)):
            acc = 0.0
            for v in stereo[i * HOP:(i + 1) * HOP, c].tolist():
                lp += 0.0344 * (v - lp)
                acc += (v - lp) ** 2
            v = math.sqrt(acc / HOP)
            env += (v - env) * (1 - math.exp(-HOP / SR / (0.015 if v > env else 0.150)))
            out[i, c] = env
    return out


def analyse(stereo):
    """Return one dict of uniforms per 60 Hz frame."""
    channels = channel_levels(stereo)
    x = stereo.mean(1)
    hist, hist_env, hist_peak, tick = np.zeros((256, 4), np.uint8), np.zeros(4), np.zeros(3), 0
    split = N * 3 // 4
    win = np.concatenate([0.5 - 0.5 * np.cos(np.pi * np.arange(split) / split),
                          0.5 + 0.5 * np.cos(np.pi * np.arange(N - split) / (N - 1 - split))])
    edges = 40.0 * (14000 / 40.0) ** (np.arange(65) / 64)
    lo = np.maximum(np.floor(edges[:-1] / (SR / N)).astype(int), 1)
    hi = np.minimum(np.maximum(np.ceil(edges[1:] / (SR / N)).astype(int), lo + 1), N // 2)
    k = lambda tau, dt=HOP / SR: 1 - math.exp(-dt / tau)
    pad = np.concatenate([np.zeros(N, np.float32), x])
    s = dict.fromkeys(("bass", "mid", "high", "energy", "flux"), 0.0)
    beat, bavg, agc, lp = 0.0, 0.12, 0.22, 0.0
    prev, spec = np.zeros(N // 2 + 1), np.zeros(64)
    peak, band, level, flow = np.zeros(8), np.zeros(8), 0.0, 0.0
    calm = dict.fromkeys(("bass", "mid", "high", "energy", "beat", "flux"), 0.0)
    tau = {"bass": (.0025, .09), "mid": (.004, .11), "high": (.003, .085), "energy": (.012, .19), "flux": (.0025, .07)}
    out = []
    for i in range(len(x) // HOP):
        chunk = x[i * HOP:(i + 1) * HOP]
        rms = math.sqrt(float(np.mean(chunk ** 2)) + 1e-10)
        acc = 0.0
        for v in chunk.tolist():
            lp += 0.01975 * (v - lp)
            acc += lp * lp
        sub = math.sqrt(acc / HOP + 1e-10)
        if rms > 0.002:
            agc += (max(rms, 0.04) - agc) * k(2.9)
        gain = 1 / max(agc * 2.8, 0.05)
        end = N + (i + 1) * HOP
        mag = np.abs(np.fft.rfft(np.clip(pad[end - N:end] * gain, -1, 1) * win)) / (N * 0.25)
        flux = float(np.maximum(mag - prev, 0).sum())
        prev = mag
        raw = {"bass": (mag[1] + mag[2]) * 1.05 * 0.55 + sub * gain * 1.45 * 0.70,
               "mid": mag[3:24].mean() * 3, "high": mag[24:141].mean() * 4.5}
        val = {n: min(math.sqrt(v), 1) for n, v in raw.items()}
        val["energy"] = min(rms / max(agc * 2.2, 0.05), 1)
        val["flux"] = min(flux / (N // 2 + 1) * 5.2, 1)
        quiet = rms < 0.0005
        for n, v in val.items():
            v = 0.0 if quiet else v
            s[n] += (v - s[n]) * k(tau[n][0 if v > s[n] else 1])
        b = 0.0 if quiet else val["bass"]
        bavg += (b - bavg) * k(0.48)
        if b > bavg * 1.28 and b > 0.20:
            beat = max(beat, min((b - bavg) * 2.5 + 0.35, 1))
        else:
            beat *= math.exp(-HOP / SR / 0.082)
        v = np.array([math.sqrt(mag[a:c].mean() * 3) for a, c in zip(lo, hi)]).clip(0, 1) * (not quiet)
        spec += (v - spec) * np.where(v > spec, k(0.0035), k(0.065))
        if i % SUB == SUB - 1:
            dt = 1 / FPS
            g = spec.reshape(8, 8).mean(1)
            peak += (g - peak) * np.where(g > peak, k(0.4, dt), k(14.0, dt))
            rel = np.minimum(g / np.maximum(peak, 0.10), 1) ** 2
            band += (rel - band) * np.where(rel > band, k(0.22, dt), k(1.1, dt))
            level += (s["energy"] - level) * k(1.8 if s["energy"] > level else 3.5, dt)
            flow += dt * (0.4 + 0.6 * level)
            for n in calm:
                v = beat * 0.6 if n == "beat" else s[n] * (0.6 if n == "flux" else 1.0)
                calm[n] += (v - calm[n]) * k(0.18 if v > calm[n] else 0.80, dt)
            now = np.array([*channels[i], s["bass"], s["high"]])
            top = np.array([now[:2].max(), now[2], now[3]])
            hist_peak += (top - hist_peak) * np.where(top > hist_peak, k(0.25, dt), k(12.0, dt))
            rel = np.minimum(now / np.maximum(hist_peak, (0.01, 0.15, 0.10))[[0, 0, 1, 2]], 1) ** 2
            hist_env += (rel - hist_env) * np.where(rel > hist_env, k(0.05, dt), k(0.22, dt))
            clock = (len(out) + 1) * dt * 32
            while tick < int(clock):
                tick += 1
                hist[tick % 256] = hist_env * 255
            wave = np.clip(pad[end - 128:end:2] * gain * 0.5 + 0.5, 0, 1)
            out.append(dict(s, beat=beat, spec=spec.copy(), wave=wave, bands=band.copy(), level=level, flow=flow, calm=dict(calm),
                            hist=hist.copy(), head=(clock % 256 - 0.5) / 256))
    return out


class Renderer:
    def __init__(self, w, h):
        self.w, self.h = w, h
        # EGL lists GPUs first and Mesa's software renderer last. Set EGL_DEVICE=0 to use a GPU.
        self.gl = moderngl.create_standalone_context(backend="egl", device_index=int(os.environ.get("EGL_DEVICE", 1)))
        self.fbo = self.gl.framebuffer([self.gl.texture((w, h), 3)])
        self.fbo.use()
        self.vbo = self.gl.buffer(np.array([-1, -1, 3, -1, -1, 3], "f4"))
        a = 2 * np.pi * (np.arange(1024) + 0.5) / 1024
        self.lut = self.gl.texture((1024, 1), 2, np.stack([np.sin(a), np.cos(a)], 1).astype("f2").tobytes(), dtype="f2")
        self.lut.repeat_y = False
        self.audio = self.gl.texture((64, 2), 4)
        self.audio.repeat_x = self.audio.repeat_y = False
        self.hist = self.gl.texture((256, 1), 4)

    def load(self, path):
        path = Path(path)
        vert = path.with_suffix(".vert")
        self.calm = "\n// CALM" in path.read_text()
        self.fixed_colors = "\n// FIXED_COLORS" in path.read_text()
        self.prog = self.gl.program(vertex_shader=vert.read_text() if vert.exists() else VERT,
                                    fragment_shader=path.read_text())
        self.vao = self.gl.vertex_array(self.prog, [(self.vbo, "2f", "a_pos")])

    def set(self, name, value):
        if name in self.prog:
            self.prog[name].value = value

    def frame(self, t, a, palette):
        if self.calm:
            a = {**a, **a["calm"]}
        rows = np.stack([a["spec"], a["wave"]])
        px = np.repeat((rows * 255).astype(np.uint8)[..., None], 4, 2)
        px[..., 3] = 255
        self.audio.write(px.tobytes())
        self.audio.use(0)
        self.lut.use(3)
        self.hist.write(a["hist"].tobytes())
        self.hist.use(4)
        self.set("u_history", 4)
        self.set("u_head", a["head"])
        self.set("u_audio", 0)
        self.set("u_sincos", 3)
        self.set("u_resolution", (self.w, self.h))
        self.set("u_jitter", (0.0, 0.0))
        self.set("u_time", t)
        for n in ("bass", "mid", "high", "energy", "beat", "flux", "level", "flow"):
            self.set("u_" + n, float(a[n]))
        if "u_bands" in self.prog:  # the compiler drops the second vec4 when a shader never reads it
            u = self.prog["u_bands"]
            u.write(a["bands"][:4 * u.array_length].astype("f4").tobytes())
        for i, c in enumerate(DEFAULT_COLORS.values() if self.fixed_colors else palette):
            self.set(f"u_color{i + 1}", tuple(c))
        self.vao.render(moderngl.TRIANGLES)
        return np.frombuffer(self.fbo.read(alignment=1), np.uint8).reshape(self.h, self.w, 3)[::-1]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=("stats", "still", "video"))
    ap.add_argument("shaders", nargs="+")
    ap.add_argument("--track", required=True)
    ap.add_argument("--start", type=float, default=40)
    ap.add_argument("--secs", type=float, default=16)
    ap.add_argument("--colors", choices=("cover", "default"), default="cover")
    ap.add_argument("--size", default="1920x1080")
    ap.add_argument("--clock", type=float, default=60, help="seconds the shader has already been running")
    ap.add_argument("--out", default="preview.png")
    o = ap.parse_args()
    w, h = map(int, o.size.split("x"))
    frames = analyse(decode(o.track, o.start, o.secs))
    for f in frames:
        f["flow"] += o.clock * 0.75
    pal = cover_palette(o.track) if o.colors == "cover" else [tuple(c) for c in DEFAULT_COLORS.values()]

    if o.mode == "stats":
        r = Renderer(320, 180)
        print(f"{'shader':<22}{'mean':>7}{'p99':>7}{'pulse':>8}{'motion':>8}")
        for path in o.shaders:
            r.load(path)
            lum = np.stack([r.frame(o.clock + i / FPS, frames[i], pal) @ np.array([.2126, .7152, .0722])
                            for i in range(FPS * 4, len(frames), 4)]) / 2.55
            means = lum.mean((1, 2))
            print(f"{Path(path).stem:<22}{means.mean():7.1f}{np.percentile(lum, 99):7.1f}"
                  f"{np.abs(np.diff(means)).mean():8.2f}{np.abs(np.diff(lum, axis=0)).mean():8.2f}")
        return

    r = Renderer(w, h)
    r.load(o.shaders[0])
    if o.mode == "still":
        Image.fromarray(r.frame(o.clock + len(frames) / FPS, frames[-1], pal)).save(o.out)
        return
    enc = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}",
                            "-r", "30", "-i", "-", "-ss", str(o.start), "-t", str(o.secs), "-i", o.track,
                            "-map", "0:v", "-map", "1:a", "-c:v", "libx264", "-crf", "17", "-pix_fmt", "yuv420p",
                            "-c:a", "aac", "-shortest", "-movflags", "+faststart", o.out], stdin=subprocess.PIPE)
    for i in range(0, len(frames), 2):
        enc.stdin.write(r.frame(o.clock + i / FPS, frames[i], pal).tobytes())
    enc.stdin.close()
    if enc.wait():
        raise SystemExit("ffmpeg failed")


if __name__ == "__main__":
    main()
