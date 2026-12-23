# Providers

The kit is provider-neutral: any Ubuntu 24.04 amd64 VPS with a public IPv4 (IPv6 if possible) works, with
cloud-init user-data at creation or, if the provider takes none, `sbin/efmesh-provision-ssh` over SSH.
**OVHcloud US, VPS-3, one box all year, is the primary path** (owner's decision, 2026-12-23; size profile
`yearround`). Vultr is the documented alternative; DigitalOcean and Hetzner are notes. Nothing below has
been done: no account was opened or used, nothing was ordered.

## OVHcloud US, VPS-3 (primary)

Read from `https://us.ovhcloud.com/vps/` on 2026-12-23 (all prices "starting at"; the commitment term was not
shown and the configurator page returned an error):

| Plan | vCores | RAM | Disk | Price |
|---|---|---|---|---|
| VPS-1 | 2 | 4 GB | | $4.54/mo |
| VPS-2 | 4 | 8 GB | | $8.50/mo |
| **VPS-3** | **6** | **12 GB** | **100 GB NVMe** | **$12.32/mo** |

Included on every plan: Anti-DDoS, a dedicated IPv4, IPv6, unmetered US traffic, and a weekly backup (which
this project must turn off: step 2). The page does not say whether cloud-init user-data is accepted at
creation, and names no US cities. They are believed to be **Vint Hill, VA** and **Hillsboro, OR**:
**unverified**. Vint Hill is the closer one to Rothbury, MI.

1. **Order** a VPS-3 in a US location, image **Ubuntu 24.04**. At checkout, check and note in the project log:
   - the real monthly price and whether it needs a 12-month commitment (docs/COST.md);
   - which US cities are offered;
   - whether the order form takes cloud-init user-data (or a "post-installation script") and an SSH key;
   - the default user name of the image (assumed `ubuntu`).
   Add the operator's SSH **public** key at order time if the form offers it; otherwise use the login OVH
   sends and add the key before step 4.
2. **Backup: OFF. The policy is no copies of raw node data**, and a disk backup of this box is exactly that:
   the ingest database (30 days) and Sonoran's (1 day), kept by OVH, outside the festival-end wipe, where we
   cannot verify its deletion. After the wipe a weekly backup would still hold the pre-wipe disk until the
   next one replaces it.
   - Turn it off or decline it at order time if the form offers that.
   - **Check** in the control panel: Bare Metal Cloud > VPS > this VPS > **Automated backup** tab, and the
     **Backup** card on the **Overview** tab. No backup may be listed and no backup option may be active.
     Look again after the first week (the first one would run then), and note the check in the project log.
   - OVH's guide (`https://docs.ovhcloud.com/en/guides/bare-metal-cloud/virtual-private-servers/using-automated-backups-on-a-vps`,
     read 2026-12-23) says "a single weekly Automated backup is included as a free service option" and
     describes cancelling only the paid Premium option ("Close", irreversible, effective at renewal). It does
     **not** say the included weekly backup can be turned off.
   - **If it cannot be turned off, the owner's decision (2026-12-23) is to accept it and say so.** Before the
     stack first starts (RUNBOOK 1 step 7), add this paragraph to the site's privacy page (efmesh-site,
     `docs/docs/2027/mqtt.md`, under "Raw data is deleted 30 days after the festival") and note it in the
     project log:

     > **One weekly copy at our server host.** Our server host, OVHcloud, keeps one automatic copy of the
     > server's disk each week, and we can't turn it off. Only OVH holds it; we never use it. Each new copy
     > replaces the last, so anything we delete, including data you asked us to delete, can stay in that
     > copy for up to 7 more days.

     Only add it once the check above shows the backup is really on: the page must not claim a copy that
     doesn't exist. Do not ask OVH to delete backups on your own.
   - No snapshots either, for the same reason.
3. **Edge Network Firewall** (control panel: Network > Public IP Addresses > the VPS's IPv4 > Edge Network
   Firewall; OVH guide `https://docs.ovhcloud.com/en/guides/bare-metal-cloud/dedicated-servers/firewall-network`,
   read 2026-12-23, which lists VPS among the supported services). What it is:
   - per IPv4 address, at most 20 rules (sequence 0-19), first match wins;
   - **stateless and with no default deny**: traffic no rule matches goes through, so it needs the final DENY,
     and return traffic of the box's own outbound connections needs its own PERMIT rules;
   - **IPv4 only** ("only available for IPv4 addresses"); OVH also turns it on by itself during an attack.

   Rules, matching the Vultr table below (nftables on the box is the inner layer, as on Vultr):

   | Seq | Action | Protocol | Ports / option | Why |
   |---|---|---|---|---|
   | 0 | PERMIT | ICMP | | path MTU, ping |
   | 1 | PERMIT | TCP | option ESTABLISHED | replies to the box's own connections (apt, ACME, Docker pulls, cloudflared over HTTP/2) |
   | 2 | PERMIT | UDP | source port 53 | DNS answers |
   | 3 | PERMIT | UDP | source port 123 | NTP answers |
   | 4 | PERMIT | UDP | source port 7844 | cloudflared over QUIC (it falls back to HTTP/2 on TCP 7844, covered by rule 1) |
   | 5 | PERMIT | TCP | destination port 22 | SSH; nftables also rate-limits per source |
   | 6 | PERMIT | TCP | destination port 80 | certbot HTTP-01 only |
   | 7 | PERMIT | TCP | destination port 443 | camp fallback (SNI) + default site |
   | 8 | PERMIT | TCP | destination port 8883 | public gateways |
   | 9 | PERMIT | TCP | destination port 8884 | camp gateways |
   | 19 | DENY | IPv4 (all) | | everything else |

   Source "any" on every rule (narrow rule 5 to the operator's and bot host's addresses if they are fixed).
   Enable the firewall after adding the rules. **IPv6 has no edge firewall**: there, the box's nftables base
   table (default drop, `host/nftables/`) is the only filter. It is the same table that protects IPv4, so the
   ports are identical. The guide also says OVH drops UDP fragments by default and QUIC "at the network edge";
   nothing here listens on UDP. If cloudflared logs QUIC failures it uses HTTP/2 instead.
4. **First boot.** If the order form took user-data, paste the yearround file with the keys filled in
   (`sbin/efmesh-provision-ssh --size yearround --operator-pubkey F --bot-pubkey F --print-user-data` prints
   it). Otherwise (the expected case): **`sbin/efmesh-provision-ssh`** from the operator machine (RUNBOOK 1,
   "No user-data at the provider"). Either way, `/etc/efmesh/CLOUD-INIT-DONE` must exist at the end.
5. **IP.** The dedicated IPv4 comes with the VPS: **no Reserved IP is needed** for a single year-round box, and
   the A records name it directly. Rebuilding:
   - OVH's "Reinstall" of the same VPS is believed to keep the VPS and its addresses (**verify in the control
     panel before relying on it**). The disk is erased, so the data goes with it. DNS stays. The SSH host key
     changes: verify the new one in the console. Then provision, bootstrap and `efmesh-cert issue` again (TLS
     keys never leave a box).
   - A new VPS (another order) has **new addresses**: update the A and AAAA records of `mqtt` and `camp-mqtt`,
     wait one TTL, then `efmesh-cert issue`. Gateways are refused until then (RUNBOOK 13's "MQTT TLS order"
     still applies). Wipe the old box first (`efmesh-wipe --now`) and cancel it.
6. **IPv6 / AAAA.** OVH's VPS IPv6 guide (`https://docs.ovhcloud.com/en/guides/bare-metal-cloud/virtual-private-servers/configure-ipv6`)
   says every VPS has an IPv6 address but older images configure only IPv4. Recent images may set up both.
   - Check: `ip -6 addr show scope global` shows the address from the control panel, and
     `ping -6 -c 3 2606:4700:4700::1111` works.
   - If it doesn't: configure it with netplan as that guide says, in a file of its own (for example
     `/etc/netplan/51-efmesh-ipv6.yaml`). efmesh-provision-ssh turned cloud-init's network handling off, so it
     is not overwritten. Note it in the project log.
   - Create the AAAA records (docs/DNS.md) **only after** `nc -6 -vz <ipv6> 8883` from outside works once the
     stack runs. Until then, publish no AAAA: IPv4 alone is fine for gateways.
7. **DDoS**: included and always on. There is no add-on to buy and no June-only switch (unlike Vultr).
8. **Teardown.**
   - Year-round, the box stays up after the festival-end wipe: RUNBOOK 10 and 11 say what to do.
   - To end the service: `sudo efmesh-wipe --now --confirm 'WIPE EF MESH DATA'`, then cancel/terminate the VPS
     in the control panel. With a commitment, it may only end at the term's end; the disk is already wiped.
     Check that no backup is listed. Delete the DNS records, the tunnel and the Access application (RUNBOOK 10).

## Vultr (alternative: two sizes, seasonal)

The plan before 2026-12-23, kept working: an 8 GB festival box May-July and, optionally, a 4 GB off-season
box (`offseason`, `festival` profiles; box moves in RUNBOOK 13).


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

## DigitalOcean (note)

- Droplet, Basic, Regular, 4 vCPU / 8 GiB, **NYC1/NYC3 or TOR1** (no Chicago). Ubuntu 24.04 x64. IPv6 on.
  Backups off.
- Advanced options, "Add Initialization scripts (free)": paste the same user-data.
- **Cloud Firewall** with the same inbound rules as the Vultr table; outbound all.
- Reserved IP: free while assigned. DDoS protection is always on and free.
- Teardown: destroy the Droplet and delete the Reserved IP.

## Hetzner Cloud (note only)

- US locations are only Ashburn (ash) and Hillsboro (hil). US prices are about 1.7 times the EU's, and only the
  older CPX line is offered there. EU locations are too far from EF.
- After Hetzner's 2026 price rises, an 8 GB US box is about **$73/mo**, per third-party blogs (not read from
  hetzner.com: unverified). That is six times the OVH VPS-3.
- If used anyway: CPX31, Ubuntu 24.04, IPv4 + IPv6. Paste the same user-data under "Cloud config". Create a
  Firewall with the Vultr table's rules. Backups off.

## Anything else

The kit assumes only:
- Ubuntu 24.04 amd64;
- cloud-init user-data at creation, or SSH as a sudo user so `sbin/efmesh-provision-ssh` can seed it;
- root reachable through `efops` with sudo;
- one public IPv4, plus IPv6 if possible.

If the provider names the network interface oddly, nothing breaks: the base firewall matches on "addressed to
this host", not on interface names.
