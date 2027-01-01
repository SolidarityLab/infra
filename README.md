# SolidarityLab/infra

Infrastructure as code for the Center for Solidarity Digital Transformation
(CSDT / ЦСДТ). Servers are changed only through pull requests to this
repository: a small agent on each server pulls `main` and applies its node's
directory. Nothing logs into the servers from outside, and no keys or
passwords are stored here.

## Layout

- `agent/` — one-time `bootstrap.sh` and the pull-based deploy agent (systemd timer, every 5 min)
- `nodes/<name>/` — desired state of one server; `apply.sh` is idempotent

| Node | Provider | Purpose |
|---|---|---|
| `l-euro-pilot` | Scaleway DEV1-M, AMS 1 | test node for the L-euro pilot |

## How a change reaches a server

1. Open a pull request that changes `nodes/<name>/` (or `agent/`).
2. Review and merge to `main`.
3. Within about 5 minutes the agent on that server pulls `main`, runs
   `nodes/<name>/apply.sh` and publishes the result at `https://<node>/status.json`
   (commit, ok/failed, last log lines). Full log on the server:
   `/var/log/leuro-agent.log`.
4. Every run (every 5 minutes, also when nothing changed) the agent rewrites
   `https://<node>/health.json`: boot time and uptime, deployed commit, the
   last nightly backup (result, time, file size, how many are kept), free disk
   and container states. It contains no secrets.

**Trust boundary:** anyone who can merge to `main` can change the servers.
Keep branch protection on `main` and review every change.

**Secrets** (e.g. database passwords) are generated on the server and never
leave it. `apply.sh` must never print secrets, because its output is public
in `status.json`.

## Node `l-euro-pilot`

- Docker Engine and Compose v2 (Ubuntu packages)
- Caddy 2 with automatic HTTPS for the hostname in `nodes/l-euro-pilot/DOMAIN`
- PostgreSQL 17, not published outside the Docker network
- nightly `pg_dump` at 03:17, 7 days kept on the node (off-site copies: to do)
- L-euro reference depositary (`/v0/` API, `/app/` holder app and demo till,
  `/issuer/` issuer dashboard, `/v/<code>` voucher links), built on the node from
  the commit of SolidarityLab/L-euro pinned in `nodes/l-euro-pilot/LEURO_COMMIT`.
  To upgrade it, change that file in a pull request.
- static status page
- `id-test.syndical.eu`: test version of "Login with Levro" (container `login`),
  with two demo sites, `red-test.syndical.eu` and `blue-test.syndical.eu`. Built
  from the `login/` folder of the SolidarityLab/kidoobi commit pinned in
  `nodes/l-euro-pilot/LOGIN_COMMIT`. Its data (volume `login_data`) is for tests
  only and is not backed up. Do not turn on Caddy access logs for it: they would
  record who enters which site and when.
- `kidoobi.io` (and `www.kidoobi.io`, redirected): static games site, the `dist/`
  folder of the `live` branch of SolidarityLab/kidoobi. `kidoobi-sync.timer`
  checks that branch every 2 minutes and deploys when it moves, so publishing
  the site = pushing to `live` (no PR here). Deployed commit:
  `https://<node>/kidoobi.json`.
- `kidoobi.io/api/`: kidoobi backend (container `kidoobi-api`, Node, no
  published ports), built from the `backend/` folder of the SolidarityLab/kidoobi
  commit pinned in `nodes/l-euro-pilot/KIDOOBI_API_COMMIT`. It serves the
  read-only PLO board-tree DB (1,755 canonical flops, 168 MB), downloaded once
  from the `boardtrees` data branch of SolidarityLab/kidoobi at the commit pinned
  in `nodes/l-euro-pilot/BOARDTREES_COMMIT`, into `/srv/l-euro/data/boardtrees-<commit>`. To upgrade the API or the DB, change
  those files in a pull request.
- `l-euro.eu` (and `www.l-euro.eu`, redirected): Levro, the person's wallet. Static site,
  the `levro/dist/` folder of the SolidarityLab/kidoobi commit pinned in
  `nodes/l-euro-pilot/LEVRO_COMMIT`; to upgrade it, change that file in a pull request.
- `syndical.eu` (and `www.syndical.eu`, redirected): placeholder page from
  `nodes/l-euro-pilot/syndical/`.
- `carecapital.tech` (and `www.carecapital.tech`, redirected): company page from
  `nodes/l-euro-pilot/carecapital/`.

Host hardening (user `csdt`, key-only SSH, no root login, UFW 22/80/443,
fail2ban, unattended upgrades) was done once by hand on 2026-11-28.

### Bootstrap (once, by the account owner)

```sh
ssh csdt@51.158.170.229 "curl -fsSL https://raw.githubusercontent.com/SolidarityLab/infra/main/agent/bootstrap.sh | sudo bash"
```

## Licence

EUPL-1.2. © 2026 Center for Solidarity Digital Transformation Association (CSDT).
