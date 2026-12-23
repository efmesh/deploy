# Cost estimate: one seasonal VPS, May-July 2027

**Recommendation: Vultr Cloud Compute, Regular Performance, 4 vCPU / 8 GB / 160 GB, Chicago (ORD).**
- **$120** for May-July.
- **About $139 all-in**: $120 for the box, ~$9 for the Reserved IPv4 and $10 for the DDoS add-on in June only.

This is inside PLAN section 11's $120-150 a year.

## Box size from the stack's needs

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

Measure on the real box in May: `docker stats`, plus `efmesh-ingest` stats JSON. Resize up or down in the
console before June. Vultr resizes upward only, so start small only if you're happy to rebuild.

## Providers compared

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

## Recommended budget (Vultr, ORD)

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
