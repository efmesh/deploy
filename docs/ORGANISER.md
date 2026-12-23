# Organiser pages on org.efmesh.com (serving wired in efmesh-stack, profile off; nothing created, nothing deployed)

owner 12-22: no crowd map and no busy levels anywhere public. Crowd views are internal: behind Cloudflare Access,
or answered by the mesh bot. The organiser pages are efmesh-pages `site/organiser/`:

| Page | Shows | Data |
|---|---|---|
| `heat.html` (stage heat) | per 15 min: nodes per stage (small stages from positions, no gateway needed), ~90 m heat grid, net flow between neighbouring stages | `data/heat.json` = efmesh-ingest `--heat-json` (heat.py): aggregates only, anything under 5 distinct pseudonyms is `"<5"` or absent, no ids |
| `flow.html` (crowd flow) | busy levels now, per-stage RF activity per hour | `data/busy.json`, `data/flow.json` (no live source wired yet; see "Not covered") |

## Hostname and Access (Cloudflare dashboard; by hand, from 1Password; not done)

- Same tunnel as `s.efmesh.com` (docs/DNS.md). Zero Trust > Networks > Tunnels > the efmesh tunnel > Public
  hostname: `org.efmesh.com` -> `http://127.0.0.1:8090`. That creates the proxied CNAME; no DNS record by hand.
- Zero Trust > Access > Applications: a **second** self-hosted application `org.efmesh.com`, action Allow,
  include `emails:` the organiser list, session 12 h, one-time PIN login. No bypass rules, no service tokens,
  no "everyone" or email-domain rules. **Decided (owner, 2026-12-22): owner only for now**; named organisers are added one by one later, never a domain rule.
- Counts are exact with the 5-node floor (owner 12-22). The mesh bot never answers area counts, only busy levels (owner 12-22).
- A deletion request removes the node; stored totals stay, and the privacy page says so (owner 12-22).
- No inbound port: cloudflared dials out. Port 8090 stays loopback (smoke `--on-host` checks it).

## Serving (efmesh-stack service `organiser`, profile `organiser`; off until the Access app exists)

`config/organiser-nginx.conf`, mounted as-is by efmesh-stack's `organiser` service: nginx on `127.0.0.1:8090`,
GET/HEAD only, no access log, the same strict CSP as the page's meta tag plus `frame-ancestors 'none'`,
`no-store`, `noindex`. It serves:

- `/srv/organiser/` = efmesh-pages `site/organiser/` **without `data/`**. The `data/` files in the repo are
  synthetic fixtures; they must never be served as real. Ship with
  `git -C efmesh-pages archive HEAD site/organiser | tar -x --exclude 'site/organiser/data' --exclude 'site/organiser/flow.html'` (flow.html has no live data source and is not shipped, lead 12-22) (no rsync --delete).
- `/data/heat.json` = the live export, from a read-only mount; every other `/data/` path is 404.

The service (efmesh-stack `compose.yml`): `nginxinc/nginx-unprivileged`, tag + digest pinned (`ORGANISER_IMAGE` in
stack.env), `read_only: true`, uid 10002 in group 10001 (ingest's group: heat.json is 0640, its directory 0750),
`cap_drop: ALL`, `no-new-privileges`, 16 MB, 0.25 CPU, `network_mode: host`, the image's entrypoint scripts
skipped. compose.prod.yaml adds only `restart: always`. Turn it on with `COMPOSE_PROFILES=access,organiser` in
stack.env, after the Access application below exists.

**Shipping the page** (by hand, once per page change): on the Mac,
`git -C ~/code/efmesh-pages archive --format=tar HEAD site/organiser > /tmp/efmesh-organiser.tar`, copy it up,
then on the box `sudo install -d -m 0755 /opt/efmesh/organiser-site && sudo tar -x -f /tmp/efmesh-organiser.tar
-C /opt/efmesh/organiser-site --strip-components=2 --exclude 'site/organiser/data' --exclude 'site/organiser/flow.html'` (flow.html has no live data source and is not shipped, lead 12-22) (no rsync --delete; remove
old files by name if a page is dropped). That is `ORGANISER_SITE_DIR` in stack.env. Locally `init.py --mode local`
does the same into `.run/organiser-site`.

### Getting heat.json to the server without sharing the ingest volume

The ingest volume (DB + busy.json) must stay mounted into efmesh-ingest only (smoke `--on-host` checks this).
So the export goes in its own volume:

Done in efmesh-stack (12-22; static checks only, not yet run live):

1. The ingest image creates `/var/lib/efmesh/internal/organiser` 0750, owned 10001:10001 (uid and gid now
   explicit), so Docker seeds the new volume with that owner. Without it the mount point would be root's, the
   write would fail and ingest would log `ALERT heat export write failed` and keep running.
2. A named volume `organiser_export`, mounted at `/var/lib/efmesh/internal/organiser` in efmesh-ingest (rw) and
   at `/srv/organiser-export` in the `organiser` service (ro). `ingest_data` is not mounted there.
3. Ingest flag `--heat-json=/var/lib/efmesh/internal/organiser/heat.json`, in the stack's command and in
   compose.prod.yaml's copy of it. It is still under ingest's internal directory and not a web root by name, so
   ingest's web-root check passes; nothing else lives in that volume.

Locally (native ingest) the same layout is `.run/internal/organiser/heat.json`, and the organiser container
mounts only that directory.

## Checks

- Stack `make verify` section 7 (local, when the stack next runs): heat.json 0640 in a 0750 directory holding
  nothing else; the organiser runs read-only as non-root with only read-only mounts and only the export
  directory; it reads heat.json, sees no busy.json, stats.json, DB or secret, can write nothing, serves heat.html
  and `/data/heat.json` and answers 404 on every other `/data/` path and 403 to POST; the public site (443 router)
  and Sonoran serve no organiser page or heat data; the site container cannot reach 127.0.0.1:8090; no other
  container mounts the export or holds heat files.
- `test/validate.sh` (compose step): organiser off without its profile; with it: read-only, non-root, digest
  pinned, <= 32 MB, host network, only the export volume (ro), ingest writes heat.json into that volume.
- Smoke `--on-host`: 8090 is loopback only; the export volume is mounted only into efmesh-ingest and organiser.
- Public build: efmesh-site `scripts/build-all.sh` runs efmesh-pages `test/public-guard.mjs` on the whole output and
  refuses organiser pages and crowd data by name and by content marker.
- Smoke: `test/smoke.sh --org-url https://org.efmesh.com/heat.html` checks the page and `data/heat.json` need
  Access (302 to cloudflareaccess.com, 401 or 403); without the flag it skips. It always checks `heat.html`,
  `heat.json` and `data/heat.json` are not served by the public site or the VPS.
- Wipe: heat rows go with the ingest DB (30-day purge and festival-end wipe, efmesh-ingest heat.py); the file is
  deleted by ingest at the wipe, and `efmesh-wipe`'s leftover check now also looks for `heat.json`.
- Teardown (RUNBOOK "After the festival"): also delete the `org.efmesh.com` public hostname and its Access app.

## Not covered

- `flow.html`'s live `busy.json` / `flow.json`: no export path exists for them yet (flow.json is a fixture built
  from SQL). Either drop that page in production or add the same kind of export; the owner's call.
- The mesh bot answers busy levels only. Area counts over the bot are not built (still an open question).
