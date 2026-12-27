#!/usr/bin/env python3
"""
Jukebox Shaders — ultra-lightweight (~0.1% idle CPU) HTTP/REST controller, MPD metadata/album-color extractor,
frosted-glass HUD renderer, and instant HDMI-CEC / visualizer bridge for Raspberry Pi 4B.
Live 2.9 ms ALSA capture + Radix-2 FFT now runs natively in C inside glviz.
"""
import asyncio
import base64
import hashlib
import http
import json
import os
import re
import socket
import struct
import subprocess
import time
from pathlib import Path
import numpy as np

BASE_DIR = Path(__file__).resolve().parent
SHADERS_DIR = BASE_DIR / "shaders"
PORT = int(os.environ.get("JUKEBOX_VIZ_PORT", "8090"))

SHADERS = []
CURRENT_INDEX = 0
SHADER_SEQ = 1
HUD_SEQ = 1
CURRENT_TRACK = {"artist": "", "title": "", "album": "", "state": "stop"}
# Used when nothing is playing or the cover is black and white: slate, terracotta, ochre, cream (the den rug).
DEFAULT_COLORS = {"c1": [0.16, 0.48, 0.72], "c2": [0.88, 0.42, 0.28], "c3": [0.80, 0.54, 0.20], "c4": [0.92, 0.80, 0.62]}
CURRENT_COLORS = DEFAULT_COLORS
CLIENTS = set()
UDP_SOCK = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
UDP_TARGET = ("127.0.0.1", 8091)

HUD_W, HUD_H = 760, 124
HUD_PATH = Path("/tmp/glviz_hud.rgba")
_FONTS = None
_HUD_CACHE = {}
_HUD_CACHE_KEY = None

ALLOWED_BLURAY_CMDS = {
    "power_on", "standby", "power_off", "play", "pause", "stop",
    "next", "prev", "eject", "menu", "top_menu", "back",
    "up", "down", "left", "right", "ok", "select",
}


def get_fonts():
    global _FONTS
    if _FONTS is not None:
        return _FONTS
    from PIL import ImageFont
    font_reg = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
    font_bold = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
    if not os.path.exists(font_reg):
        font_reg = font_bold
    _FONTS = (
        ImageFont.truetype(font_bold, 16),
        ImageFont.truetype(font_bold, 26),
        ImageFont.truetype(font_reg, 18),
    )
    return _FONTS


def _build_hud_bytes(idx: int) -> bytes:
    """Render translucent rounded HUD pill for shader index `idx` into raw flipped RGBA bytes."""
    from PIL import Image, ImageDraw
    s = SHADERS[idx % len(SHADERS)]
    img = Image.new("RGBA", (HUD_W, HUD_H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle(
        [1, 1, HUD_W - 2, HUD_H - 2],
        radius=18,
        fill=(10, 12, 20, 200),
        outline=(255, 255, 255, 48),
        width=2,
    )
    f_meta, f_title, f_sub = get_fonts()
    meta = f"{s['title'].upper()}  ·  {s['author'].upper()}  ({(idx % len(SHADERS)) + 1}/{len(SHADERS)})"
    title = CURRENT_TRACK.get("title") or s["title"]
    artist = CURRENT_TRACK.get("artist") or ""
    album = CURRENT_TRACK.get("album") or ""
    sub = " — ".join([x for x in (artist, album) if x]) if CURRENT_TRACK.get("title") else f"by {s['author']}"

    def trunc(txt, max_chars):
        return txt if len(txt) <= max_chars else txt[: max_chars - 1] + "…"

    draw.text((24, 18), trunc(meta, 62), font=f_meta, fill=(185, 215, 235, 215))
    draw.text((24, 46), trunc(title, 42), font=f_title, fill=(255, 255, 255, 248))
    draw.text((24, 82), trunc(sub, 58), font=f_sub, fill=(210, 218, 228, 200))
    return img.transpose(Image.FLIP_TOP_BOTTOM).tobytes()


def _track_hud_key():
    return (
        CURRENT_TRACK.get("artist", ""),
        CURRENT_TRACK.get("title", ""),
        CURRENT_TRACK.get("album", ""),
    )


def prebuild_all_huds():
    """Pre-render all 8 shader HUD pills in memory (~3 MB total) so shader switches take < 0.3 ms!"""
    global _HUD_CACHE, _HUD_CACHE_KEY
    if not SHADERS:
        return
    tkey = _track_hud_key()
    cache = {}
    for i in range(len(SHADERS)):
        try:
            cache[i] = _build_hud_bytes(i)
        except Exception:
            pass
    _HUD_CACHE = cache
    _HUD_CACHE_KEY = tkey


def write_hud_bytes(raw: bytes):
    global HUD_SEQ
    tmp = Path("/tmp/glviz_hud.rgba.tmp")
    tmp.write_bytes(raw)
    tmp.replace(HUD_PATH)
    HUD_SEQ += 1


def render_hud_rgba(idx: int = None):
    """Write HUD pill instantly from RAM cache (0.3 ms), or render on miss."""
    try:
        if not SHADERS:
            return
        i = (CURRENT_INDEX if idx is None else idx) % len(SHADERS)
        if _HUD_CACHE_KEY == _track_hud_key() and i in _HUD_CACHE:
            write_hud_bytes(_HUD_CACHE[i])
            return
        raw = _build_hud_bytes(i)
        if _HUD_CACHE_KEY != _track_hud_key():
            _HUD_CACHE.clear()
        _HUD_CACHE[i] = raw
        write_hud_bytes(raw)
    except Exception:
        pass


async def render_hud_async(idx: int):
    await asyncio.to_thread(render_hud_rgba, idx)
    send_control_packet()


def send_control_packet():
    """Send the 316-byte ControlPacket (magic 'KVIZ') to glviz over loopback UDP :8091."""
    try:
        spath = ""
        if SHADERS:
            spath = str(SHADERS_DIR / f"{SHADERS[CURRENT_INDEX % len(SHADERS)]['id']}.glsl")
        c1 = CURRENT_COLORS["c1"]
        c2 = CURRENT_COLORS["c2"]
        pkt = struct.pack(
            "<I3f3fII256s3f3f",
            0x5A49564B,  # "KVIZ"
            float(c1[0]), float(c1[1]), float(c1[2]),
            float(c2[0]), float(c2[1]), float(c2[2]),
            SHADER_SEQ,
            HUD_SEQ,
            spath.encode("utf-8")[:255],
            *map(float, CURRENT_COLORS["c3"]),
            *map(float, CURRENT_COLORS["c4"]),
        )
        UDP_SOCK.sendto(pkt, UDP_TARGET)
    except Exception:
        pass


def load_shaders():
    global SHADERS
    items = []
    if SHADERS_DIR.exists():
        for path in sorted(SHADERS_DIR.glob("*.glsl")):
            code = path.read_text(encoding="utf-8")
            title = path.stem.title()
            author = "Unknown"
            for line in code.splitlines()[:6]:
                m = re.match(r"^\s*//\s*TITLE:\s*(.+)$", line, re.I)
                if m:
                    title = m.group(1).strip()
                m = re.match(r"^\s*//\s*AUTHOR:\s*(.+)$", line, re.I)
                if m:
                    author = m.group(1).strip()
            items.append({
                "id": path.stem,
                "title": title,
                "author": author,
                "code": code,
            })
    SHADERS = items


def fetch_cover(uri: str):
    """Cover art for one track as a PIL image, or None when moOde only has its placeholder."""
    import io
    import urllib.parse
    import urllib.request
    from PIL import Image
    if not uri:
        return None
    url = "http://127.0.0.1/coverart.php/" + urllib.parse.quote(uri)
    with urllib.request.urlopen(url, timeout=4) as r:
        if "default" in r.geturl().rsplit("/", 1)[-1]:
            return None
        return Image.open(io.BytesIO(r.read())).convert("RGB")


def palette_from_image(img):
    """Pick four distinct colours from a cover, most characteristic first. None if it is black and white."""
    from PIL import Image
    px = np.asarray(img.resize((56, 56), Image.BOX), dtype=np.float32).reshape(-1, 3) / 255.0
    # Opponent colour space: lightness, red-green, yellow-blue. Close enough to how different colours look.
    def opp(c):
        return np.stack([c.mean(-1), c[..., 0] - c[..., 1], (c[..., 0] + c[..., 1]) / 2 - c[..., 2]], -1) * (0.6, 1.3, 1.0)
    pts = opp(px)
    # k-means, seeded by farthest points so the same cover always gives the same colours
    seeds = [int(np.argmax(np.abs(pts[:, 1]) + np.abs(pts[:, 2])))]
    dist = ((pts - pts[seeds[0]]) ** 2).sum(1)
    for _ in range(9):
        seeds.append(int(dist.argmax()))
        dist = np.minimum(dist, ((pts - pts[seeds[-1]]) ** 2).sum(1))
    centres = pts[seeds].copy()
    for _ in range(12):
        label = ((pts[:, None] - centres[None]) ** 2).sum(2).argmin(1)
        for k in range(len(centres)):
            if (label == k).any():
                centres[k] = pts[label == k].mean(0)
    groups = [(px[label == k].mean(0), float((label == k).mean())) for k in range(len(centres)) if (label == k).sum() > 12]
    cols = np.array([g[0] for g in groups])
    share = np.array([g[1] for g in groups])
    chroma = cols.max(1) - cols.min(1)
    weight = np.sqrt(share) * chroma * np.clip(cols.max(1) * 3.0, 0, 1)
    if chroma.max() < 0.10 or weight.max() < 0.03:
        return None
    picked = [int(weight.argmax())]
    hue = opp(cols / np.maximum(cols.max(1, keepdims=True), 0.05))
    while len(picked) < 4:
        far = np.min([np.sqrt(((hue - hue[i]) ** 2).sum(1)) for i in picked], axis=0)
        score = (weight + 0.04 * np.sqrt(share)) * np.clip(far - 0.12, 0, 0.7)
        if score.max() <= 1e-4:
            break
        picked.append(int(score.argmax()))
    out = []
    for i in picked:
        c = cols[i] * max(1.0, 0.45 / max(float(cols[i].max()), 1e-3))
        out.append([round(float(v), 3) for v in np.clip(c, 0.03, 0.96)])
    # A cover with few colours is filled out with lamplight and ochre, which suit the room.
    for spare in ([0.92, 0.74, 0.52], [0.80, 0.52, 0.18], [0.45, 0.42, 0.40]):
        if len(out) < 4:
            out.append(spare)
    return {f"c{i + 1}": c for i, c in enumerate(out)}


def extract_colors_from_cover(uri: str):
    try:
        img = fetch_cover(uri)
        return palette_from_image(img) if img else None
    except Exception as e:
        print(f"cover colours failed for {uri!r}: {e}", flush=True)
        return None


async def mpd_metadata_loop():
    """Poll MPD every 1.5s for track/palette changes and heartbeat control packet to glviz."""
    global CURRENT_TRACK, CURRENT_COLORS
    last_track_key = None
    while True:
        try:
            proc = await asyncio.create_subprocess_exec(
                "mpc", "-f", "%artist%\t%title%\t%album%\t%file%", "status",
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL
            )
            out, _ = await proc.communicate()
            lines = out.decode("utf-8", errors="replace").splitlines()
            if len(lines) >= 2 and "\t" in lines[0]:
                parts = lines[0].split("\t")
                artist = parts[0] if len(parts) > 0 else ""
                title = parts[1] if len(parts) > 1 else ""
                album = parts[2] if len(parts) > 2 else ""
                uri = parts[3] if len(parts) > 3 else ""
                state = "play" if "[playing]" in lines[1] else ("pause" if "[paused]" in lines[1] else "stop")
                CURRENT_TRACK = {"artist": artist, "title": title, "album": album, "state": state}
                key = f"{artist}|{album}|{title}"
                if key != last_track_key and state == "play":
                    last_track_key = key
                    await asyncio.to_thread(render_hud_rgba)
                    send_control_packet()
                    asyncio.create_task(asyncio.to_thread(prebuild_all_huds))
                    CURRENT_COLORS = await asyncio.to_thread(extract_colors_from_cover, uri) or DEFAULT_COLORS
                    send_control_packet()
            else:
                CURRENT_TRACK = {"artist": "", "title": "", "album": "", "state": "stop"}
            send_control_packet()
        except Exception:
            pass
        await asyncio.sleep(1.5)


async def run_bg(cmd):
    """Fire-and-forget local command asynchronously (zero HTTP response blocking)."""
    try:
        proc = await asyncio.create_subprocess_exec(
            *cmd, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL
        )
        await proc.wait()
    except Exception:
        pass


async def ensure_glviz_running():
    """Start glviz via jukebox-viz on if not already running (background task, zero HTTP latency)."""
    try:
        proc = await asyncio.create_subprocess_exec(
            "pgrep", "-x", "glviz",
            stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL
        )
        if await proc.wait() != 0:
            await run_bg(["/usr/local/bin/jukebox-viz", "on"])
    except Exception:
        pass


async def handle_client(reader: asyncio.StreamReader, writer: asyncio.StreamWriter):
    global CURRENT_INDEX, SHADER_SEQ
    sock = writer.get_extra_info("socket")
    if sock is not None:
        try:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        except Exception:
            pass
    try:
        raw_req = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), timeout=5.0)
    except Exception:
        writer.close()
        return

    lines = raw_req.decode("latin1").split("\r\n")
    if not lines:
        writer.close()
        return
    parts = lines[0].split(" ")
    if len(parts) < 2:
        writer.close()
        return
    path = parts[1].split("?")[0]

    def send_http(status: int, ctype: str, body: bytes):
        reason = http.HTTPStatus(status).phrase
        hdr = (
            f"HTTP/1.1 {status} {reason}\r\n"
            f"Content-Type: {ctype}\r\n"
            f"Content-Length: {len(body)}\r\n"
            "Cache-Control: no-cache\r\n"
            "Connection: close\r\n\r\n"
        )
        writer.write(hdr.encode() + body)

    if path == "/" or path == "/index.html":
        html = (BASE_DIR / "index.html").read_bytes()
        send_http(200, "text/html; charset=utf-8", html)
    elif path == "/api/shaders":
        meta = [{"index": i, "id": s["id"], "title": s["title"], "author": s["author"]} for i, s in enumerate(SHADERS)]
        send_http(200, "application/json", json.dumps({"current": CURRENT_INDEX, "shaders": meta}).encode())
    elif path in ("/api/shader/next", "/api/shader/prev") or path.startswith("/api/shader/select/"):
        if not SHADERS:
            load_shaders()
        if SHADERS:
            if path == "/api/shader/next":
                CURRENT_INDEX = (CURRENT_INDEX + 1) % len(SHADERS)
            elif path == "/api/shader/prev":
                CURRENT_INDEX = (CURRENT_INDEX - 1) % len(SHADERS)
            else:
                target = path.split("/")[-1]
                for i, s in enumerate(SHADERS):
                    if s["id"] == target or str(i) == target:
                        CURRENT_INDEX = i
                        break
            s = SHADERS[CURRENT_INDEX]
            SHADER_SEQ += 1
            if _HUD_CACHE_KEY == _track_hud_key() and CURRENT_INDEX in _HUD_CACHE:
                write_hud_bytes(_HUD_CACHE[CURRENT_INDEX])
                send_control_packet()
            else:
                # Fire shader switch UDP FIRST (<0.05 ms), then render & push HUD asynchronously!
                send_control_packet()
                asyncio.create_task(render_hud_async(CURRENT_INDEX))
            if path in ("/api/shader/next", "/api/shader/prev"):
                asyncio.create_task(ensure_glviz_running())
            send_http(200, "application/json", json.dumps({
                "ok": True, "index": CURRENT_INDEX, "id": s["id"], "title": s["title"], "author": s["author"]
            }).encode())
        else:
            send_http(404, "application/json", b'{"error":"no shaders"}')
    elif path in ("/api/viz/toggle", "/api/viz/on", "/api/viz/off"):
        action = path.split("/")[-1]
        asyncio.create_task(run_bg(["/usr/local/bin/jukebox-viz", action]))
        send_http(200, "application/json", json.dumps({"ok": True, "action": action}).encode())
    elif path == "/api/cec/claim":
        asyncio.create_task(run_bg(["/usr/local/bin/jukebox-cec", "claim"]))
        send_http(200, "application/json", b'{"ok":true,"cec":"claim"}')
    elif path.startswith("/api/cec/bluray/"):
        cmd = path.split("/")[-1]
        if cmd in ALLOWED_BLURAY_CMDS:
            asyncio.create_task(run_bg(["/usr/local/bin/jukebox-cec", "bluray", cmd]))
            send_http(200, "application/json", json.dumps({"ok": True, "bluray": cmd}).encode())
        else:
            send_http(400, "application/json", b'{"error":"invalid bluray cmd"}')
    elif path == "/api/reload":
        load_shaders()
        render_hud_rgba()
        send_control_packet()
        send_http(200, "application/json", json.dumps({"ok": True, "count": len(SHADERS)}).encode())
    elif path == "/api/colors":
        send_http(200, "application/json", json.dumps({"track": CURRENT_TRACK, "colors": CURRENT_COLORS}).encode())
    elif path == "/api/fps":
        try:
            data = Path("/tmp/glviz_fps.json").read_bytes()
            send_http(200, "application/json", data)
        except Exception:
            send_http(200, "application/json", b'{"fps":0}')
    else:
        send_http(404, "text/plain", b"Not Found")

    await writer.drain()
    writer.close()


async def main():
    load_shaders()
    get_fonts()
    prebuild_all_huds()
    render_hud_rgba()
    send_control_packet()
    print(f"Jukebox Shaders listening on :{PORT} ({len(SHADERS)} shaders loaded, default={SHADERS[0]['id'] if SHADERS else 'none'})", flush=True)
    server = await asyncio.start_server(handle_client, "0.0.0.0", PORT)
    await asyncio.gather(
        server.serve_forever(),
        mpd_metadata_loop(),
    )


if __name__ == "__main__":
    asyncio.run(main())
