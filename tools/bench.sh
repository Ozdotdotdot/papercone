#!/bin/bash
# Show each shader on the TV for a few seconds and print its real frame rate, then put back what was showing.
# Usage: tools/bench.sh [shader-id ...]   (default: all; PI=user@host to change target)
ssh "${PI:-moode@moode}" python3 - "$@" <<'PY'
import json, sys, time, urllib.request
get = lambda p: json.load(urllib.request.urlopen("http://127.0.0.1:8090" + p, timeout=5))
d = get("/api/shaders")
print(f"{'shader':<20}{'fps':>7}{'worst ms':>10}{'gpu ms':>8}")
for s in [s for s in d["shaders"] if not sys.argv[1:] or s["id"] in sys.argv[1:]]:
    get("/api/shader/select/" + s["id"])
    time.sleep(5)
    f = get("/api/fps")
    if not f.get("shader", "").endswith(s["id"] + ".glsl"):
        raise SystemExit("renderer is not showing " + s["id"] + "; is the visualizer on?")
    print(f"{s['id']:<20}{f['fps']:>7}{f['max_ms']:>10}{f['gpu_ms']:>8}")
get("/api/shader/select/" + d["shaders"][d["current"]]["id"])
PY
