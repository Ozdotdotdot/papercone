#!/bin/bash
# Copy this repo to the Pi, build the renderer there, and restart what was running.
# Usage: ./deploy.sh [ssh-target]   (default moode@moode)
set -euo pipefail
cd "$(dirname "$0")"
PI="${1:-moode@moode}"
DEST=/opt/jukebox-shaders

ssh "$PI" "sudo install -d -o \$(id -un) -g \$(id -gn) $DEST"

# The Pi's shaders folder mirrors the repo, so a shader deleted here disappears there too.
rsync -a --delete shaders/ "$PI:$DEST/shaders/"
rsync -a server/ renderer/ "$PI:$DEST/"
rsync -a bin/ systemd/ "$PI:/tmp/jukebox-deploy/"

ssh "$PI" bash -s <<'REMOTE'
set -euo pipefail
cd /opt/jukebox-shaders
gcc -O3 -march=native -mtune=native -Wall -Wextra glviz.c -o glviz.new -lSDL2 -lGLESv2 -lasound -lpthread -lm
sudo install -m 755 /tmp/jukebox-deploy/jukebox-viz /tmp/jukebox-deploy/jukebox-cec /usr/local/bin/
sudo install -m 644 /tmp/jukebox-deploy/jukebox-shaders.service /etc/systemd/system/

was_on=$(jukebox-viz status)
showing=$(curl -s http://127.0.0.1:8090/api/shaders |
  python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["shaders"][d["current"]]["id"])' || true)
jukebox-viz off >/dev/null
mv glviz.new glviz
sudo systemctl daemon-reload
sudo systemctl enable -q jukebox-shaders
sudo systemctl restart jukebox-shaders
for _ in $(seq 40); do curl -sf http://127.0.0.1:8090/api/shaders >/dev/null && break; sleep 0.25; done
[ -n "$showing" ] && curl -s "http://127.0.0.1:8090/api/shader/select/$showing" >/dev/null
[ "$was_on" = "visualizer=on" ] && jukebox-viz on
curl -s http://127.0.0.1:8090/api/shaders | python3 -c 'import json,sys
for s in json.load(sys.stdin)["shaders"]: print(s["index"] + 1, s["title"], "-", s["author"])'
REMOTE
