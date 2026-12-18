#!/usr/bin/env bash
# Serves kidoobi.io: follows the `live` branch of SolidarityLab/kidoobi and
# copies its built dist/ folder to the web root whenever that branch moves.
# Run every 2 minutes by kidoobi-sync.timer (and once by apply.sh).
# Deploying the site = pushing to `live` in SolidarityLab/kidoobi.
set -euo pipefail
BRANCH=live
SRC=/opt/kidoobi-src
WEB=/srv/l-euro/kidoobi        # bind-mounted into Caddy: replace contents, keep the directory
STATUS=/srv/l-euro/site/kidoobi.json
URL=https://github.com/SolidarityLab/kidoobi.git

[ -d "$SRC/.git" ] || git clone -q "$URL" "$SRC"
git -C "$SRC" remote set-url origin "$URL"
git -C "$SRC" fetch -q origin "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH"
NEW=$(git -C "$SRC" rev-parse "origin/$BRANCH")
OLD=$(cat "$WEB/.kidoobi-commit" 2>/dev/null || echo none)
[ "$NEW" = "$OLD" ] && exit 0

git -C "$SRC" checkout -q --detach "$NEW"
[ -f "$SRC/dist/index.html" ] || { echo "kidoobi: $NEW has no dist/index.html, not deployed" >&2; exit 1; }

# stage next to the web root, then swap the contents in one quick step
STAGE="$WEB.next"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -r "$SRC/dist/." "$STAGE/"
echo "$NEW" > "$STAGE/.kidoobi-commit"
chmod -R u=rwX,go=rX "$STAGE"
install -d -m 755 "$WEB"
find "$WEB" -mindepth 1 -delete
mv "$STAGE"/* "$STAGE"/.kidoobi-commit "$WEB"/
rmdir "$STAGE"

printf '{"branch":"%s","commit":"%s","deployedAt":"%s"}\n' "$BRANCH" "$NEW" "$(date -u +%FT%TZ)" > "$STATUS"
echo "kidoobi: deployed $BRANCH at ${NEW:0:7}"
