#!/usr/bin/env bash
# Pull-based deploy agent. Runs from a systemd timer as root.
# Fetches the repository; when nodes/<target>/ changed since the last applied commit
# (or the last run failed), runs nodes/<target>/apply.sh and publishes a status file.
set -uo pipefail
SRC="${LEURO_SRC:-/opt/csdt-infra}"
BRANCH="${LEURO_BRANCH:-main}"
TARGET="${LEURO_TARGET:-l-euro-pilot}"
STATE=/var/lib/leuro-agent; LOG=/var/log/leuro-agent.log
STATUS_DIR=/srv/l-euro/site
mkdir -p "$STATE" "$STATUS_DIR"
exec 9>"$STATE/lock"; flock -n 9 || exit 0
log(){ echo "$(date -Is) $*" >> "$LOG"; }
# Heartbeat: health.json is rewritten on every run (every 5 minutes), also when
# nothing is deployed. It holds no secrets: uptime, last backup, disk, containers.
health(){
  python3 - "$STATE" "$STATUS_DIR/health.json" <<'H' || true
import datetime as dt, json, os, subprocess, sys
state, out = sys.argv[1:3]
def run(*c):
    try: return subprocess.run(c, capture_output=True, text=True, timeout=20).stdout.strip()
    except Exception: return ""
def read(p):
    try: return open(p).read().strip()
    except OSError: return None
now = dt.datetime.now(dt.timezone.utc)
up = float(open("/proc/uptime").read().split()[0])
iso = lambda t: dt.datetime.fromtimestamp(t, dt.timezone.utc).isoformat(timespec="seconds")
dumps = sorted((e for e in os.scandir("/srv/l-euro/backups") if e.name.endswith(".dump")),
               key=lambda e: e.stat().st_mtime) if os.path.isdir("/srv/l-euro/backups") else []
svc = dict(l.split("=", 1) for l in run("systemctl", "show", "leuro-backup.service",
           "-p", "Result", "-p", "ExecMainExitTimestamp").splitlines() if "=" in l)
st = os.statvfs("/")
ps = run("docker", "compose", "--project-directory", "/srv/l-euro", "ps", "--format", "{{.Service}} {{.State}} {{.Status}}")
h = {"time": now.isoformat(timespec="seconds"),
     "bootedAt": iso(now.timestamp() - up), "uptimeHours": round(up / 3600, 1),
     "deploy": {"commit": read(f"{state}/applied"), "result": read(f"{state}/result")},
     "backup": {"lastResult": svc.get("Result") or None, "lastRunAt": svc.get("ExecMainExitTimestamp") or None,
                "latest": dumps[-1].name if dumps else None,
                "latestAt": iso(dumps[-1].stat().st_mtime) if dumps else None,
                "latestBytes": dumps[-1].stat().st_size if dumps else None,
                "kept": len(dumps), "offsite": False},
     "disk": {"usedPercent": round(100 * (1 - st.f_bavail / st.f_blocks), 1),
              "freeGB": round(st.f_bavail * st.f_frsize / 1e9, 1)},
     "containers": ps.splitlines()}
tmp = out + ".tmp"
open(tmp, "w").write(json.dumps(h, ensure_ascii=False, indent=2) + "\n")
os.replace(tmp, out)
H
}
trap health EXIT
cd "$SRC" || { log "missing $SRC"; exit 1; }
git fetch -q origin "$BRANCH" || { log "fetch failed"; exit 1; }
NEW=$(git rev-parse "origin/$BRANCH")
OLD=$(cat "$STATE/applied" 2>/dev/null || true)
LAST=$(cat "$STATE/result" 2>/dev/null || echo none)
if [ "$NEW" = "$OLD" ] && [ "$LAST" = ok ]; then exit 0; fi
if [ -n "$OLD" ] && [ "$LAST" = ok ] && git diff --quiet "$OLD" "$NEW" -- "nodes/$TARGET" agent; then
  echo "$NEW" > "$STATE/applied"; exit 0
fi
git reset -q --hard "$NEW"
install -m 755 agent/leuro-agent.sh /usr/local/sbin/leuro-agent
log "apply $TARGET at $NEW"
OUT=$(mktemp)
if bash "nodes/$TARGET/apply.sh" > "$OUT" 2>&1; then RES=ok; else RES=failed; fi
cat "$OUT" >> "$LOG"
echo "$RES" > "$STATE/result"; echo "$NEW" > "$STATE/applied"
log "result $RES"
python3 - "$NEW" "$RES" "$OUT" "$TARGET" > "$STATUS_DIR/status.json" <<'P'
import json, sys, datetime
commit, res, out, target = sys.argv[1:5]
tail = open(out, errors="replace").read().splitlines()[-40:]
print(json.dumps({"target": target, "commit": commit, "result": res,
  "time": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
  "log_tail": tail}, ensure_ascii=False, indent=2))
P
rm -f "$OUT"
