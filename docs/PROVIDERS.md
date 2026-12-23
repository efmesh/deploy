# Providers

The kit is provider-neutral: any Ubuntu 24.04 amd64 VPS with cloud-init user-data, a public IPv4 and IPv6
works. **Vultr is the primary path** (owner suggested it; cheapest, and the only Chicago region of the three:
docs/COST.md). Nothing below has been done: no account was opened or used.

## Vultr (primary)

1. **Firewall Group** `efmesh` (Network > Firewall). This is the outer layer; nftables on the box is the inner one.

   | Proto | Port | Source | Why |
   |---|---|---|---|
   | TCP | 22 | anywhere (or the operator's address and the bot host's uplink, if fixed) | SSH; nftables also rate-limits per source |
   | TCP | 80 | anywhere | certbot HTTP-01 only |
   | TCP | 443 | anywhere | camp fallback (SNI) + default site |
   | TCP | 8883 | anywhere | public gateways |
   | TCP | 8884 | anywhere | camp gateways |
   | ICMP | | anywhere | path MTU, ping |

   Add the same rules for IPv6. Everything else is dropped.
2. **Reserved IP**: IPv4 in Chicago (ORD). It keeps the address across a rebuild and a move to another size
   (RUNBOOK 13). Release it at teardown.
3. **Deploy**:
   - Cloud Compute, Shared CPU, Regular Performance, **vc2-4c-8gb** for the festival, **vc2-2c-4gb** off-season
     (docs/COST.md "Two sizes"; changing size later is a new box, RUNBOOK 13);
   - location **Chicago**;
   - image **Ubuntu 24.04 LTS x64**.
   Then:
   - Additional features: **Enable IPv6** on; **Auto Backups off** (policy: no copies of raw data; docs/COST.md);
     **DDoS Protection** on for June only;
   - attach the Reserved IP and the Firewall Group;
   - SSH keys: optional (cloud-init sets the operator key);
   - hostname `efmesh-ef27` (festival) or `efmesh-offseason`.
4. **Cloud-Init User-Data**: paste the size's file (`cloud-init/user-data.yaml` for the festival,
   `user-data.offseason.yaml` off-season) with the two `REPLACE_` public keys filled in.
   Vultr runs it on first boot; its "Startup Scripts" are not needed.
5. **Watch the first boot** in the console (View Console): `cloud-init status --wait` ends with "done", and
   `/etc/efmesh/CLOUD-INIT-DONE` exists. Vultr's image has ufw on; cloud-init disables and purges it so our
   nftables tables are the only host firewall.
6. **Snapshots**: none while the box holds data. An optional snapshot of a freshly bootstrapped box *before*
   the stack first starts holds no node data (about $0.05/GB-month), but cloud-init plus bootstrap rebuilds the
   box in about 15 minutes, so it isn't needed.
7. **Teardown**: Destroy the instance, delete the Reserved IP and the Firewall Group (RUNBOOK 10).

## DigitalOcean (fallback)

- Droplet, Basic, Regular, 4 vCPU / 8 GiB, **NYC1/NYC3 or TOR1** (no Chicago). Ubuntu 24.04 x64. IPv6 on.
  Backups off.
- Advanced options, "Add Initialization scripts (free)": paste the same user-data.
- **Cloud Firewall** with the same inbound rules as the Vultr table; outbound all.
- Reserved IP: free while assigned. DDoS protection is always on and free.
- Teardown: destroy the Droplet and delete the Reserved IP.

## Hetzner Cloud (note only)

- US locations are only Ashburn (ash) and Hillsboro (hil). US prices are about 1.7 times the EU's, and only the
  older CPX line is offered there. EU locations are too far from EF.
- If used anyway: CPX31, Ubuntu 24.04, IPv4 + IPv6. Paste the same user-data under "Cloud config". Create a
  Firewall with the Vultr table's rules. Backups off.

## Anything else

The kit assumes only:
- Ubuntu 24.04 amd64;
- cloud-init user-data;
- root reachable through `efops` with sudo;
- one public IPv4, plus IPv6 if possible.

If the provider names the network interface oddly, nothing breaks: the base firewall matches on "addressed to
this host", not on interface names.
