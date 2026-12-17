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
install -d -m 755 "$D" "$D/site"
install -d -m 700 "$D/backups"
install -m 644 "$HERE/compose.yaml" "$D/compose.yaml"
install -m 644 "$HERE/Caddyfile" "$D/Caddyfile"
install -m 644 "$HERE/site/index.html" "$D/site/index.html"
# kidoobi.io static site: the built dist/ folder of SolidarityLab/kidoobi at
# the commit pinned in KIDOOBI_COMMIT (same pattern as LEURO_COMMIT).
# Public repo: anonymous HTTPS clone. Private repo: create the file
# KIDOOBI_PRIVATE in this directory; the node then clones over SSH with a
# read-only deploy key it generates itself. Its PUBLIC half is printed below
# (safe to publish) and must be added under the repo's Settings > Deploy keys.
# While KIDOOBI_COMMIT is PENDING the site is skipped.
KIDOOBI_COMMIT="$(cat "$HERE/KIDOOBI_COMMIT")"
KSRC=/opt/kidoobi-src
KKEY=/root/.ssh/kidoobi_deploy
install -d -m 755 "$D/kidoobi"
if [ "$KIDOOBI_COMMIT" != PENDING ]; then
  if [ -f "$HERE/KIDOOBI_PRIVATE" ]; then
    install -d -m 700 /root/.ssh
    [ -f "$KKEY" ] || ssh-keygen -q -t ed25519 -N '' -C "l-euro-pilot kidoobi deploy" -f "$KKEY"
    echo "kidoobi deploy key (public): $(cat "$KKEY.pub")"
    printf 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n' > /root/.ssh/known_hosts_github
    export GIT_SSH_COMMAND="ssh -i $KKEY -o IdentitiesOnly=yes -o UserKnownHostsFile=/root/.ssh/known_hosts_github -o StrictHostKeyChecking=yes"
    KURL=git@github.com:SolidarityLab/kidoobi.git
  else
    KURL=https://github.com/SolidarityLab/kidoobi.git
  fi
  [ -d "$KSRC/.git" ] || git clone -q "$KURL" "$KSRC"
  git -C "$KSRC" remote set-url origin "$KURL"
  if [ "$(git -C "$KSRC" rev-parse HEAD)" != "$KIDOOBI_COMMIT" ]; then
    git -C "$KSRC" fetch -q origin
    git -C "$KSRC" checkout -q --detach "$KIDOOBI_COMMIT"
  fi
  unset GIT_SSH_COMMAND
  echo "kidoobi source: $(git -C "$KSRC" rev-parse --short HEAD)"
  # sync in place: the directory itself is bind-mounted into Caddy
  find "$D/kidoobi" -mindepth 1 -delete
  cp -r "$KSRC/dist/." "$D/kidoobi/"
  chmod -R u=rwX,go=rX "$D/kidoobi"
elif [ -d "$HERE/kidoobi" ]; then
  # temporary: until SolidarityLab/kidoobi exists, serve the copy in this repo
  echo "kidoobi: KIDOOBI_COMMIT is PENDING, serving nodes/l-euro-pilot/kidoobi/"
  find "$D/kidoobi" -mindepth 1 -delete
  cp -r "$HERE/kidoobi/." "$D/kidoobi/"
  chmod -R u=rwX,go=rX "$D/kidoobi"
else
  echo "kidoobi: KIDOOBI_COMMIT is PENDING, site skipped"
fi
install -m 700 "$HERE/backup.sh" "$D/backup.sh"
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

# 5. Start / update the stack
cd "$D"
docker compose pull -q --ignore-buildable
docker compose build -q api
docker compose up -d --remove-orphans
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
ufw status | sed -n '1,4p' || true
[ "$code" = 200 ] && [ "$api" = 200 ]
