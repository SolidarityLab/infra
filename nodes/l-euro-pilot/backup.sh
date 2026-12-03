#!/usr/bin/env bash
set -euo pipefail
cd /srv/l-euro
# Write to a temporary file first, so that a failed dump never looks like a backup.
f="backups/leuro-$(date +%F).dump"
docker compose exec -T db pg_dump -U leuro -Fc leuro > "$f.part"
[ -s "$f.part" ] && mv "$f.part" "$f"
find backups -name 'leuro-*.dump' -mtime +7 -delete
