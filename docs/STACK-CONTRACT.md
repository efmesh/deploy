# What efmesh-deploy expects from efmesh-stack

`~/code/efmesh-stack` is built by another agent at the same time. This kit does **not** edit it; it uses it as
is. This page records the interface as read on 12-22 (`compose.yml` and `scripts/init.py`, uncommitted), and
the changes production needs. They are proposals for the stack's owner, not edits.

## Used as is

| Item | Value in efmesh-stack | Used by |
|---|---|---|
| compose file | `/opt/efmesh/stack/compose.yml`, `name: efmesh`, Sonoran via `include:` | `efmesh-compose`, `efmesh-stack.service` |
| services | `broker`, `router` (`network_mode: service:broker`), `site`, `efmesh-ingest` (`network_mode: host`), `organiser` (profile `organiser`, host network, 127.0.0.1:8090; docs/ORGANISER.md), Sonoran `timescaledb`, `migrate`, `web`, `ingest`, `jobs`; `mesh-graph` and `backup` behind profiles (off) | `efmesh-logins` (SIGHUP `broker`), `efmesh-cert` (restart `broker site`), wipe, smoke |
| secrets dir | `.run/` = `broker/`, `certs/`, `secrets/*.pw`, `secrets/status.token`, `sonoran.env` | `.run` is a **symlink to /etc/efmesh/secrets** (efmesh-secrets-init) |
| generator | `scripts/init.py --mode prod`, run **once** by efmesh-secrets-init | |
| volumes | `ingest_data`, `organiser_export` (heat.json only: rw in ingest, ro in organiser), plus Sonoran's `tsdb_data`, `meshgraph_data`, `terrain_cache`, `landcover_cache`, `coverage_cache` | wipe keeps only `terrain_cache` and `landcover_cache` |
| env | `EFMESH_BROKER_DIR`, `EFMESH_INGEST_DIR`, `EFMESH_DEPLOY_DIR`, `ORGANISER_SITE_DIR`, `ORGANISER_IMAGE`, `STAGES_GEOJSON`, `CAMP_SNI`, `EFMESH_SIZE`, `FESTIVAL_END` | `/etc/efmesh/stack.env` + `/etc/efmesh/festival.env` |
| sizing env | `*_MEM`, `JOBS_MEMORY_LIMIT`, `TSDB_*` (Postgres settings), `SONORAN_WEB_WORKERS`, `SONORAN_JOBS_MEMORY_LIMITS`, `INGEST_BATCH_SIZE` | `config/size/<EFMESH_SIZE>.env`, the last `--env-file` (docs/COST.md "Two sizes") |
| Sonoran feed (P6 option c) | efmesh-ingest `--sanitize-root=EFS --sanitize-cleanup-stamp=/run/efmesh-stamps/sonoran-cleanup.ok`; stack mounts `${SANITIZE_STAMP_DIR}` there read-only; Sonoran `MQTT_TOPICS` = `msh/EFS` only; `scripts/sonoran_cleanup.py --container efmesh-timescaledb-1 --stamp ...` | `compose.prod.yaml` (same flags), `stack.env` `SANITIZE_STAMP_DIR=/var/lib/efmesh/state/stamps`, `efmesh-sonoran-cleanup.timer` |
| uids | mosquitto 1883, ingest 10001 (gid 10001), organiser 10002 (gid 10001), cloudflared 65532 | file owners (docs/SECRETS.md) |
| ports | 8883, 8884 and 443 published on the broker; Sonoran web on 127.0.0.1:8000; 8885 and 8443 in the broker's netns only; 8787 on host loopback | smoke test, base firewall |

The production override (`compose/compose.prod.yaml`) adds three things:
- `--festival-end` with **no default** (and repeats the stack's `--sanitize-*` and `--heat-json` flags, since it
  replaces the command);
- `restart: always` on broker, ingest and organiser;
- the `cloudflared` service under profile `access`.

`test/validate.sh` merges it with a scratch copy of the stack (`docker compose config`). On 12-22 it merged
cleanly, mesh-graph and backup stayed off, no internal port was published on 0.0.0.0, and an empty
`FESTIVAL_END` was refused.

## Changes production needs (proposals for efmesh-stack)

1. **`--festival-end=${FESTIVAL_END:-2027-06-28}` has a default.** A missing date silently becomes a wrong one
   (EF's last day is June 27; the default is one day later). Production overrides it with `:?`. The stack's own
   compose should use `:?` too.
2. **`init.py --mode prod` writes the example camp `camp-sherwood`** (password, hash and the efmesh-broker
   example ACL block with `!ca000001`). It also rewrites `acl` and `passwd-camp` from scratch on every run, which
   would delete real camps. efmesh-secrets-init strips the example, and efmesh-guard refuses if it reappears or the
   camp count drops. Better: prod mode writes no example camp and never overwrites an existing `passwd-camp` or
   camp ACL blocks.
3. **init.py writes `broker/passwd`, `acl` and the certs at 0644** (needed for Colima locally). Production
   hardens them to 0600 with owner uids. The stack's prod mode could do that itself.
4. **Sonoran ingest vs the privacy page (PREFLIGHT P6, blocking).** Sonoran stores raw node ids, names, telemetry,
   neighbor info and a day of positions. That is the owner's decision: either Sonoran's ingest is off during EF, or the
   page changes first.
5. The ingest container verifies the broker against the system CA bundle (`/etc/ssl/certs/ca-certificates.crt`).
   That's fine, because the LE chain is in it. Pinning ISRG Root X1 (`vendor/isrg-root-x1.pem`) would match the
   firmware exactly.
6. `cloudflared` is not in the stack. This kit adds it (profile `access`) so the stack stays usable locally
   without Cloudflare.
