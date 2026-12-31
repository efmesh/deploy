# Cost estimate

## Current plan (2026-12-23): one OVHcloud US VPS-3, all year

**OVHcloud US VPS-3: 6 vCores, 12 GB RAM, 100 GB NVMe, one box running year-round** (size profile
`yearround`; docs/PROVIDERS.md). It replaces the Vultr plan below.

| | Per year |
|---|---|
| VPS-3, $12.32/mo x 12 | **$147.84, about $148** |
| Anti-DDoS, dedicated IPv4, IPv6, unmetered US traffic | included, $0 |
| Included weekly backup | $0, and it must be **off** (policy: no copies of raw node data; PROVIDERS step 2) |
| Reserved IP, DDoS add-on, box moves | none needed |
| **Total** | **about $148**, inside PLAN section 11's $120-150 a year |

Against the Vultr options below (Chicago, read 2026-12-22): year-round with two boxes (4 GB Aug-Apr + 8 GB
May-July) **about $347**; festival box only, May-July, **about $139**; 8 GB all 12 months about $526. So OVH
costs about the same as the festival-only Vultr box, and it runs all year on more RAM and cores.

**Verify at checkout** (prices read 2026-12-23 from `https://us.ovhcloud.com/vps/`; the configurator page
returned an error, so these weren't visible):
- the prices are **"starting at"**: the real price for VPS-3 in the chosen US location, before tax;
- whether that price needs a **12-month commitment**, what the no-commitment monthly price is, and what ending
  early costs;
- that the backup can be turned off (if not: a blocker for the owner, PROVIDERS step 2).
Record the answers in the project log; if the real yearly figure is over $150, that is the owner's call.

Capacity, from the caps (MiB, `docker compose config`, every production profile on; `config/size/yearround.env`):

| Service | yearround (12 GB) | festival (8 GB, Vultr) |
|---|---|---|
| TimescaleDB | 4096 (shared_buffers 1 GB, effective_cache_size 3 GB, work_mem 16 MB, 40 conn.) | 2048 |
| Sonoran web (1 worker) / ingest / jobs | 1024 / 768 / 1024 | 768 / 512 / 768 |
| efmesh-ingest (batch 5000) | 768 | 512 |
| broker | 768 | 512 |
| router / site / organiser | 64 / 32 / 16 | 64 / 32 / 16 |
| cloudflared | 256 (not measured) | no cap |
| **Total, long-running** | **8816 of a 9830 budget** (80 % of 12 GiB) | 5232 |

Sonoran's one-shot `migrate` is capped at 512 MiB and runs before web, ingest and jobs, so it is not in the
total. 6 vCores give more headroom for reconnect storms than the festival box's 4. 100 GB of disk is plenty
(images about 6 GB, journald capped at 400 MB, databases small with 30-day and 1-day retention). Traffic is
unmetered. Measure with `docker stats` on the box in the first weeks and during EF.

The festival-end wipe still ends each season on this box: after July 28 the stack stays down until the next
festival's last day is set (RUNBOOK 11, "One year-round box after the wipe").

---

## Superseded: the Vultr analysis (2026-12-22/23), kept as the alternative

Everything below was the plan before 2026-12-23. It still describes the Vultr alternative (`festival`,
`offseason`, `offseason-2gb` profiles), and its measurements still hold.

### One seasonal VPS, May-July 2027

**Recommendation: Vultr Cloud Compute, Regular Performance, 4 vCPU / 8 GB / 160 GB, Chicago (ORD).**
- **$120** for May-July.
- **About $139 all-in**: $120 for the box, ~$9 for the Reserved IPv4 and $10 for the DDoS add-on in June only.

This is inside PLAN section 11's $120-150 a year.

### Box size from the stack's needs

efmesh-stack was not yet committed on 12-22 and has no production measurements. The sizing below adds up the
memory caps set in its `compose.yml` and Sonoran override, plus measured numbers from the other repos.

| Component | Memory cap (efmesh-stack) | CPU need | Source |
|---|---|---|---|
| broker (mosquitto) | 256 MB | low. TLS handshakes and PBKDF2 at reconnect storms: about 300 gateways reconnecting at once costs a few CPU-seconds | stack compose; efmesh-sim CGNAT runs |
| router (haproxy) + site (nginx) | 64 + 32 MB | negligible | stack compose |
| efmesh-ingest | 256 MB | low. 600k envelopes in 7.8 s on this Mac (load test), against an EF peak of about 0.5 env/s per gateway | efmesh-ingest LOG 12-21 |
| TimescaleDB | 1 GB (stack default) | moderate | Sonoran override |
| Sonoran web / ingest / jobs | 512 / 384 / 512 MB (jobs via sonoran.env; Sonoran's own default is unlimited) | low: the stack sets `COVERAGE_ENABLED=false`, `GAPS_ENABLED=false` | Sonoran override, sonoran.env.in, vendor compose |
| OS, Docker, page cache | about 0.8-1 GB | | |
| **Total** | **about 4 GB of caps + 1 GB base** | | |

- **4 GB** boxes are too tight. Sonoran's compose notes that its coverage job is OOM-killed on every run on its 3.4 GB dev box. The stack turns coverage off, but that leaves little headroom.
- **8 GB** leaves room for Postgres cache and an EF-night burst. `stack.env.example` raises the caps for it:
  TimescaleDB 2 GB, Sonoran web 768 MB, ingest 512 MB.
- **4 vCPU** gives headroom for reconnect storms (TLS + PBKDF2) while TimescaleDB works.
- **Disk:** 160 GB is far more than needed. Images are about 6 GB (timescaledb-ha alone is 4.2 GB), Sonoran
  retention is 1 day, ingest's DB is small, and journald is capped at 400 MB.
- **Traffic:** about 30-300 gateways times ~210 B at ~0.5/s is under 100 GB a month, against 4 TB included.

If PREFLIGHT P6 goes the "no Sonoran ingest" way, a **2 vCPU / 4 GB** box (Vultr $20/mo, **$60** for 3 months)
is enough.

Measure on the real box in May: `docker stats`, plus `efmesh-ingest` stats JSON. Vultr resizes upward only,
so a move to another size is a rebuild: `sbin/efmesh-migrate` (RUNBOOK 13). For the year-round off-season box,
see "Two sizes" below: these numbers are for the festival.

### Two sizes: a year-round test server (off-season box + festival box)

the owner wants the server up all year so people can test their nodes any time, without paying for the 8 GB
box all year. The kit now has three size profiles (`config/size/*.env`, picked by `EFMESH_SIZE` in
stack.env, one cloud-init file each). Only sizing changes between them; every privacy and security setting
(k >= 5, ACLs, TLS, 30-day retention, the festival-end wipe) is identical, and `test/validate.sh` proves it by
comparing the merged compose models. Moving between sizes is a new box plus `sbin/efmesh-migrate`
(RUNBOOK 13), because Vultr upgrades a plan but cannot downgrade it.

Memory caps per service, MiB (`docker compose config`, every production profile on):

| Service | offseason, 4 GB (vc2-2c-4gb) | offseason-2gb, 2 GB | festival, 8 GB (vc2-4c-8gb) | Measured locally 12-23 (peak) |
|---|---|---|---|---|
| TimescaleDB | 1024 (shared_buffers 256 MB, work_mem 4 MB, 40 conn.) | 512 (128 MB, 2 MB, 40) | 2048 (512 MB, 16 MB, 40) | 94-97 under a 320 cap |
| Sonoran web (1 worker) | 384 | 192 | 768 | 109 |
| Sonoran ingest | 256 | 160 | 512 | 80 |
| Sonoran jobs | 512 | 400 | 768 | 376 (96 steady) |
| efmesh-ingest (batch) | 192 (1000) | 96 (1000) | 512 (5000) | 36 |
| broker | 128 | 64 | 512 | 4-7 |
| router / site / organiser | 32 / 16 / 16 | 32 / 16 / 16 | 64 / 32 / 16 | 15 / 5 / - |
| cloudflared | 64 (assumed) | 64 (assumed) | no cap (as before) | not measured |
| **Total, long-running** | **2624 of a 3276 budget** (80 % of 4 GiB) | **1552 of 1638** | **5232** (4720 without Sonoran ingest), unchanged | |

Sonoran's one-shot `migrate` is capped at 256 / 192 MiB on the small boxes and runs before web, ingest and
jobs start, so it is not added to the total. The festival column is exactly the old 8 GB setup; its Postgres
values are what timescaledb-tune picked for a 2 GB cap on 4 vCPUs, now pinned.

Assumptions: off-season traffic is a few test nodes at a time. The databases stay small because ingest keeps
30 days and Sonoran 1 day. cloudflared's 64 MiB is not measured. **2 GB is workable on paper but has little
headroom**: Sonoran jobs (376 MB peak in the seeded run) gets 400 MiB. Start on 4 GB, run `docker stats` for a
few weeks, then decide. `efmesh-guard` refuses to start a size on a box with less RAM than it needs.

**A year, Vultr ORD.** Prices from the table below, read 2026-12-22. "Box-months" are whole months, as the
672 h monthly cap makes a full month cost the monthly price.

| | Festival box only, May-July (the plan above) | 4 GB Aug-Apr + 8 GB May-July | 2 GB Aug-Apr + 8 GB May-July |
|---|---|---|---|
| Off-season box | $0 | 9 x $20 = $180 | 9 x ~$10 = ~$90 (**unverified**: the 2 GB plan's price is not in this file) |
| Festival box (vc2-4c-8gb) | 3 x $40 = $120 | $120 | $120 |
| Reserved IPv4 (~$3/mo, lower confidence) | ~$9 | ~$36 (12 months) | ~$36 |
| DDoS add-on, June only | $10 | $10 | $10 |
| Two box moves (both boxes billed for a few hours each) | $0 | about $1-2 (hourly: $0.055/h for 8 GB; $20/672 h ≈ $0.03/h for 4 GB, derived) | about $1-2 |
| **Year** | **about $139** | **about $347** | **about $257** (unverified) |
| For comparison: 8 GB all 12 months | | 12 x $40 + ~$36 + $10 = about $526 | |

Year-round on 4 GB costs about **$208 more** than the seasonal plan and about $180 less than keeping the 8 GB box
all year. Both year-round columns are above PLAN section 11's $120-150 a year: that is the owner's call.

One gap: the festival-end wipe still ends the season. After the wipe (July 28) the off-season box can only
start once the next festival's last day is set in `festival.env` (RUNBOOK 11 and 13). Until the owner confirms
it, there is no server, which saves those months.

### Providers compared

Prices are USD, excluding tax, **read 2026-12-22**. vultr.com returned HTTP 403 to automated reads, so Vultr plan
prices come from Vultr's public no-login API and its docs.

| | **Vultr** (recommended) | DigitalOcean | Hetzner Cloud |
|---|---|---|---|
| 4 vCPU / 8 GB plan | vc2-4c-8gb: 160 GB, 4 TB, **$40/mo** ($0.055/h) | Basic Regular: 160 GiB, 5 TB, **$48/mo** ($0.07143/h) | CPX31 (US): 160 GB, 3 TB, **€62.99/mo** (EU CPX32 is €35.99; the US gets only the older CPX line) |
| 2 vCPU / 4 GB plan | vc2-2c-4gb: 80 GB, 3 TB, $20/mo | 80 GiB, 4 TB, $24/mo | CPX21 (US): 3 vCPU, 80 GB, 2 TB, €32.49/mo |
| **May-July (92 days), 8 GB** | **$120** (hourly, capped at 672 h a month, so each month is full price) | **$144** (bundled plans capped at 672 h a month) | **about €189** (3 × monthly; cap not confirmed) |
| May-July, 4 GB | $60 | $72 | about €97 |
| US Midwest near Michigan | **Chicago (ORD)**; both plans and the DDoS add-on available there | **none**: nearest with Regular plans is NYC1/NYC3 or TOR1 | **none**: US is Ashburn VA and Hillsboro OR only |
| Bandwidth | 3-4 TB/mo included; overage $0.01/GB | 4-5 TB included; overage $0.01/GiB | 2-3 TB (US); overage €1/TB |
| DDoS protection | paid add-on: **$10/mo per instance**, 10 Gbps, L3/L4, all locations; free baseline not documented | free, always on, L3/L4; traffic is blackholed if an attack exceeds capacity | free, automatic |
| Snapshots | $0.05/GB-month (compressed) | $0.06/GB-month | €0.0143/GB-month |
| Auto backups | 20% of the instance price | weekly 20% / daily 30% | about 20% |
| Static IPv4 | Reserved IP about $3/mo ($0.004/h) | Reserved IP free while assigned ($5/mo unassigned) | floating IPv4 €3/mo; primary IPv4 included |
| IPv6 | available (terms not confirmed on 12-22) | available (terms not confirmed) | free |
| cloud-init | yes (Cloud-Init User-Data); startup scripts also | yes (user data) | yes (user data) |
| Firewall at provider | Firewall Groups, v4 + v6, listed at $0 | Cloud Firewalls, free | Firewalls, free |

Sources, all read 2026-12-22:
- Vultr:
  - plans and prices: `https://api.vultr.com/v2/plans`;
  - regions and Chicago availability: `https://api.vultr.com/v2/regions` and `https://api.vultr.com/v2/regions/ord/availability`;
  - 672 h billing cap: `https://docs.vultr.com/products/compute/cloud-compute`;
  - overage: `https://docs.vultr.com/support/platform/billing/what-is-the-bandwidth-overage-rate`;
  - DDoS: `https://docs.vultr.com/support/platform/billing/how-much-does-ddos-protection-cost` and `https://docs.vultr.com/ddos-protection`;
  - firewall: `https://docs.vultr.com/product-overviews/firewall-groups`;
  - snapshot, backup and Reserved IP prices: docs.vultr.com search results. **Lower confidence: confirm in the console.**
- DigitalOcean:
  - `https://www.digitalocean.com/pricing/droplets`;
  - `https://docs.digitalocean.com/products/droplets/details/pricing`;
  - `https://docs.digitalocean.com/platform/regional-availability`;
  - `https://docs.digitalocean.com/products/networking/ddos`;
  - `https://docs.digitalocean.com/products/networking/reserved-ips/details/pricing`.
- Hetzner:
  - `https://www.hetzner.com/cloud`;
  - `https://www.hetzner.com/cloud/regular-performance`;
  - `https://docs.hetzner.com/cloud/servers/overview`;
  - `https://docs.hetzner.com/general/others/ipv4-pricing`.

### Recommended budget (Vultr, ORD)

| Item | Months | Cost |
|---|---|---|
| vc2-4c-8gb, May 1 - Jul 31 | 3 | $120.00 |
| Reserved IPv4 (same address across rebuilds; release at teardown) | 3 | ~$9 |
| DDoS protection add-on, June only (festival month) | 1 | $10.00 |
| Snapshots / auto backups | 0 | $0: off by policy while data exists; cloud-init rebuilds the box |
| Bandwidth overage | | $0 expected |
| Cloudflare (DNS, Tunnel, Access free plan) | | $0 |
| **Total** | | **about $139** (4 GB box instead: about $79) |

Why Vultr:
- It is the only one of the three with a **Chicago** region, the closest to Rothbury MI (latency matters little;
  reliability and the US Midwest path from Starlink and carriers do a bit).
- It is the cheapest at both sizes, and it is already the plan's pick.

Watch-outs:
- DDoS protection is a paid add-on, not free.
- Vultr's Ubuntu image ships ufw enabled; cloud-init removes it.

DigitalOcean is the fallback: $144, free always-on DDoS, NYC or Toronto. Hetzner US is the most expensive here
and has no Midwest location.

Saving: start the box mid-May instead of May 1 (the freeze is May 15; the bench can use the local stack until
then) and it costs about $20 less.
