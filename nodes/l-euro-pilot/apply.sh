#!/usr/bin/env bash
# Desired state of the L-euro pilot test node. Idempotent; run by the deploy agent as root.
# Never print secrets here: the output is published in status.json.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
D=/srv/l-euro
export DEBIAN_FRONTEND=noninteractive

# 1. Docker Engine + Compose v2 (Ubuntu packages)
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  apt-get update -q
  apt-get -y -q install docker.io docker-compose-v2
fi
if [ ! -f /etc/docker/daemon.json ]; then
  printf '{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }\n' > /etc/docker/daemon.json
  systemctl restart docker
fi
systemctl enable --now docker >/dev/null
id csdt >/dev/null 2>&1 && usermod -aG docker csdt

# 2. Source of the L-euro reference depositary, pinned by commit
LEURO_COMMIT="$(cat "$HERE/LEURO_COMMIT")"
SRC=/opt/l-euro-src
[ -d "$SRC/.git" ] || git clone -q https://github.com/SolidarityLab/L-euro.git "$SRC"
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$LEURO_COMMIT" ]; then
  git -C "$SRC" fetch -q origin
  git -C "$SRC" checkout -q --detach "$LEURO_COMMIT"
fi
echo "l-euro source: $(git -C "$SRC" rev-parse --short HEAD)"

# 3. Files
install -d -m 755 "$D" "$D/site" "$D/syndical" "$D/carecapital"
install -d -m 700 "$D/backups"
install -m 644 "$HERE/compose.yaml" "$D/compose.yaml"
install -m 644 "$HERE/Caddyfile" "$D/Caddyfile"
install -m 644 "$HERE/site/index.html" "$D/site/index.html"
install -m 644 "$HERE/syndical/index.html" "$D/syndical/index.html"
install -m 644 "$HERE/carecapital/index.html" "$D/carecapital/index.html"
# kidoobi.io static site: kidoobi-sync.sh follows the `live` branch of
# SolidarityLab/kidoobi (timer every 2 min); see that script.
install -m 755 "$HERE/kidoobi-sync.sh" "$D/kidoobi-sync.sh"
install -m 644 "$HERE/kidoobi-sync.service" /etc/systemd/system/kidoobi-sync.service
install -m 644 "$HERE/kidoobi-sync.timer" /etc/systemd/system/kidoobi-sync.timer
install -m 700 "$HERE/backup.sh" "$D/backup.sh"
# kidoobi.io backend (API source + board-tree DB); see that script.
"$HERE/kidoobi-api.sh"
# "Login with Levro" test node and demo sites; see that script.
"$HERE/login.sh"
# Levro wallet on l-euro.eu (static site); see that script.
"$HERE/levro.sh"
if [ ! -f "$D/.env" ]; then
  ( umask 077
    printf 'POSTGRES_PASSWORD=%s\nDOMAIN=%s\n' "$(openssl rand -hex 24)" \
      "$(cat "$HERE/DOMAIN")" > "$D/.env" )
  echo "generated $D/.env (not shown)"
fi
if ! grep -q '^ADMIN_TOKEN=' "$D/.env"; then
  printf 'ADMIN_TOKEN=%s\n' "$(openssl rand -hex 32)" >> "$D/.env"
  echo "added ADMIN_TOKEN to $D/.env (not shown)"
fi
# keep DOMAIN in .env in sync with the repository
sed -i "s|^DOMAIN=.*|DOMAIN=$(cat "$HERE/DOMAIN")|" "$D/.env"

# 4. Nightly database backup (03:17 server time, 7 days kept on the node)
install -m 644 "$HERE/leuro-backup.service" /etc/systemd/system/leuro-backup.service
install -m 644 "$HERE/leuro-backup.timer" /etc/systemd/system/leuro-backup.timer
systemctl daemon-reload
systemctl enable --now leuro-backup.timer >/dev/null
systemctl enable --now kidoobi-sync.timer >/dev/null
rm -f /srv/l-euro/kidoobi/.kidoobi-commit 2>/dev/null || true  # force one sync now
"$D/kidoobi-sync.sh"

# 5. Start / update the stack
cd "$D"
docker compose pull -q --ignore-buildable
docker compose build -q api kidoobi-api login
docker compose up -d --remove-orphans
if [ -f /srv/l-euro/data/.restart-kidoobi-api ]; then
  docker compose restart kidoobi-api && rm -f /srv/l-euro/data/.restart-kidoobi-api
fi
# The Caddyfile is a bind mount of a file that install(1) replaces, so a running
# container keeps the old copy: restart Caddy when the file differs from the
# version it was last (re)started with.
STAMP=/var/lib/leuro-agent/caddyfile.sha256
if [ "$(sha256sum < "$D/Caddyfile")" != "$(cat "$STAMP" 2>/dev/null)" ]; then
  echo "Caddyfile changed: restarting caddy"
  docker compose restart caddy
  install -d /var/lib/leuro-agent
  sha256sum < "$D/Caddyfile" > "$STAMP"
fi
for i in $(seq 1 30); do
  docker compose ps --format '{{.Service}} {{.Health}}' | grep -q '^db healthy' && break; sleep 2
done
docker compose ps --format 'table {{.Service}}\t{{.State}}\t{{.Status}}'

# 6. Checks
code=$(curl -s -o /dev/null -w '%{http_code}' --retry 6 --retry-delay 10 --retry-all-errors "https://$(cat "$HERE/DOMAIN")/" || true)
echo "https: $code"
api=$(curl -s -o /dev/null -w '%{http_code}' --retry 6 --retry-delay 5 --retry-all-errors "https://$(cat "$HERE/DOMAIN")/v0/health" || true)
echo "api: $api"
kapi=$(curl -s -o /dev/null -w '%{http_code}' --retry 6 --retry-delay 5 --retry-all-errors "https://kidoobi.io/api/health" || true)
echo "kidoobi api: $kapi"
login=$(curl -s -o /dev/null -w '%{http_code}' --retry 6 --retry-delay 5 --retry-all-errors "https://id-test.syndical.eu/health" || true)
echo "login test: $login"
levro=$(curl -s -o /dev/null -w '%{http_code}' --retry 6 --retry-delay 5 --retry-all-errors "https://l-euro.eu/" || true)
echo "levro: $levro"
ufw status | sed -n '1,4p' || true
[ "$code" = 200 ] && [ "$api" = 200 ]
