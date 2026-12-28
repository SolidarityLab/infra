#!/usr/bin/env bash
# Serves l-euro.eu: the static site in levro/dist/ of the SolidarityLab/kidoobi commit pinned in
# LEVRO_COMMIT. Run by apply.sh. Idempotent.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=/opt/levro-src
WEB=/srv/l-euro/levro          # bind-mounted into Caddy: replace contents, keep the directory
COMMIT="$(cat "$HERE/LEVRO_COMMIT")"

install -d -m 755 "$WEB"
[ "$(cat "$WEB/.levro-commit" 2>/dev/null)" = "$COMMIT" ] && { echo "levro: ${COMMIT:0:7}"; exit 0; }

[ -d "$SRC/.git" ] || git clone -q https://github.com/SolidarityLab/kidoobi.git "$SRC"
git -C "$SRC" fetch -q origin "$COMMIT"
git -C "$SRC" checkout -q --detach "$COMMIT"
[ -f "$SRC/levro/dist/index.html" ] || { echo "levro: $COMMIT has no levro/dist/index.html, not deployed" >&2; exit 1; }

# stage next to the web root, then swap the contents in one quick step
STAGE="$WEB.next"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -r "$SRC/levro/dist/." "$STAGE/"
echo "$COMMIT" > "$STAGE/.levro-commit"
chmod -R u=rwX,go=rX "$STAGE"
find "$WEB" -mindepth 1 -delete
mv "$STAGE"/* "$STAGE"/.levro-commit "$WEB"/
rmdir "$STAGE"
echo "levro: deployed ${COMMIT:0:7}"
