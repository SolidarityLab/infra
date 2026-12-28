#!/usr/bin/env bash
# Test version of "Login with Levro": source (commit of SolidarityLab/kidoobi pinned in LOGIN_COMMIT,
# folder login/) and the secrets the two demo sites share with the node. Run by apply.sh. Idempotent.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=/opt/login-src
CONF=/srv/l-euro/login
COMMIT="$(cat "$HERE/LOGIN_COMMIT")"

[ -d "$SRC/.git" ] || git clone -q https://github.com/SolidarityLab/kidoobi.git "$SRC"
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$COMMIT" ]; then
  git -C "$SRC" fetch -q origin
  git -C "$SRC" checkout -q --detach "$COMMIT"
fi
echo "login source: $(git -C "$SRC" rev-parse --short HEAD)"

install -d -m 700 "$CONF"
if [ ! -f "$CONF/clients.json" ]; then
  red="$(openssl rand -hex 32)"; blue="$(openssl rand -hex 32)"
  ( umask 077
    printf 'CLIENT_SECRET=%s\n' "$red" > "$CONF/red.env"
    printf 'CLIENT_SECRET=%s\n' "$blue" > "$CONF/blue.env"
    cat > "$CONF/clients.json.part" <<J
[
  { "client_id": "red-test", "client_name": "Red site", "client_secret": "$red",
    "redirect_uris": ["https://red-test.syndical.eu/callback"] },
  { "client_id": "blue-test", "client_name": "Blue site", "client_secret": "$blue",
    "redirect_uris": ["https://blue-test.syndical.eu/callback"] }
]
J
  )
  chown 1000 "$CONF/clients.json.part"   # user "node" in the container
  mv "$CONF/clients.json.part" "$CONF/clients.json"
  echo "generated secrets of the demo sites (not shown)"
fi
