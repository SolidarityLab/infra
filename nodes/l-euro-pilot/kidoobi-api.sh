#!/usr/bin/env bash
# kidoobi.io backend: source of the API (pinned commit of SolidarityLab/kidoobi, folder backend/)
# and its read-only data (PLO board-tree DB: the `boardtrees` data branch of
# SolidarityLab/kidoobi at the commit pinned in BOARDTREES_COMMIT).
# Run by apply.sh. Idempotent; downloads the DB only when that commit changes.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=/opt/kidoobi-api-src
DATA=/srv/l-euro/data
COMMIT="$(cat "$HERE/KIDOOBI_API_COMMIT")"
DB_SHA="$(cat "$HERE/BOARDTREES_COMMIT")"
DB_URL="https://codeload.github.com/SolidarityLab/kidoobi/tar.gz/$DB_SHA"

[ -d "$SRC/.git" ] || git clone -q https://github.com/SolidarityLab/kidoobi.git "$SRC"
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$COMMIT" ]; then
  git -C "$SRC" fetch -q origin
  git -C "$SRC" checkout -q --detach "$COMMIT"
fi
echo "kidoobi-api source: $(git -C "$SRC" rev-parse --short HEAD)"

install -d -m 755 "$DATA"
DIR="$DATA/boardtrees-$DB_SHA"
if [ ! -f "$DIR/index.json" ]; then
  TMP="$DATA/boardtrees.download"
  curl -fsSL --retry 5 -o "$TMP.tgz" "$DB_URL"
  rm -rf "$TMP"; mkdir -p "$TMP"; tar -xzf "$TMP.tgz" -C "$TMP" --strip-components=1; rm -f "$TMP.tgz"
  [ -f "$TMP/index.json" ] || { echo "boardtrees: archive has no index.json" >&2; exit 1; }
  chmod -R u=rwX,go=rX "$TMP"; rm -rf "$DIR"; mv "$TMP" "$DIR"
  echo "boardtrees: installed ${DB_SHA:0:12}"
  touch "$DATA/.restart-kidoobi-api"   # apply.sh restarts the API so it loads the new DB
fi
ln -sfn "boardtrees-$DB_SHA" "$DATA/boardtrees"   # relative: valid inside the container too
# keep only the current DB
find "$DATA" -maxdepth 1 -name 'boardtrees-*' -type d ! -path "$DIR" -exec rm -rf {} +
echo "boardtrees: $(du -sh "$DIR" | cut -f1) in $DIR"
