# Festival-day checklist

One page to work from during the festival week. It adds no new procedure: every line points at the
[RUNBOOK](RUNBOOK.md) or [PREFLIGHT](PREFLIGHT.md) section that has the detail. Run commands on the VPS as
`efops` with `sudo` unless a line says "operator machine". The owner decides anything that contacts people,
changes DNS, spends money or transmits on the mesh; the operator runs the commands.

Dates (RUNBOOK header, owner to confirm): EF runs **June 24-27, 2027**, last day **2027-06-27**; the wipe is
due **2027-07-28 00:00 UTC**.

Tick a line only when its check printed the expected result. Anything red: stop, fix or get a written waiver
from the owner, then re-run the check.

---

## A. The week before (from about June 17)

- [ ] **Freeze** (RUNBOOK 9): `sudo apt-mark hold docker.io containerd runc`. No reboots during EF days
      (check `/var/run/reboot-required` and reboot only outside them).
- [ ] **Certificate** valid through July 5: `sudo efmesh-cert check`, and
      `systemctl list-timers 'efmesh*' certbot.timer`. Renew early if needed
      (`certbot renew --force-renewal`, RUNBOOK 9).
- [ ] **Festival date set**: `/etc/efmesh/festival.env` has `FESTIVAL_END=2027-06-27` (RUNBOOK 1 step 4).
      `sudo efmesh-guard` prints `ok: size ..., wipe due ...` with the right wipe date.
- [ ] **Wipe timer armed**: `systemctl list-timers efmesh-wipe.timer` lists it (PREFLIGHT P9).
- [ ] **Pre-flight** re-run in full: every line of [PREFLIGHT](PREFLIGHT.md) is PASS or has the owner's
      written waiver (RUNBOOK 1 step 6 says to run it again before EF week).
- [ ] **Provider backups off**: the provider console lists no backup or snapshot (PREFLIGHT P18).
- [ ] **DDoS**: nothing to do on OVH (always on); on the Vultr alternative, turn it on for June (RUNBOOK 9).
- [ ] **Camp logins** made for every registered camp gateway (RUNBOOK 3, `efmesh-logins camp-add`), cards
      printed, and `sudo efmesh-logins camp-list` matches the camp list.
- [ ] **Smoke test** green from the operator machine and `--on-host` (RUNBOOK 2). Revoke and shred the
      throwaway camp afterwards.
- [ ] **Alerts reach someone**: the Kuma push URL is set (`/etc/efmesh/secrets/secrets/kuma_push_url`,
      docs/SECRETS.md) and the on-call operator for each day is named. Alerts go to the journal and Kuma
      only, never to texts (RUNBOOK 12).
- [ ] **Busy bot stays off**: it is on hold for 2027 (no on-site internet-connected node). Stage busy levels
      are worked out on each phone by the EF Mesh app (efmesh-app `spec/BUSY.md`); nothing on the server is
      needed for them.

## B. Arrival on site (first day, before gates)

- [ ] Operator machine has: the SSH key for `efops`, the 1Password "EF Mesh" vault offline-capable, the
      `efgw` password file (`~/efmesh/efgw.pw`, 0600) for the smoke test, and a phone hotspot as a second
      uplink.
- [ ] From the site's own network (Starlink or a carrier), run the operator-machine half of the smoke test
      (RUNBOOK 2). This is the first proof that a real festival uplink reaches `mqtt.efmesh.com` and
      `camp-mqtt.efmesh.com:443`.
- [ ] Note which uplinks work: 8883 (Wi-Fi gateways), 8884 and 443/SNI (camps). Some carrier NATs block
      8883/8884; 443 is the fallback and never bans (RUNBOOK 5).

## C. Gateways up

Gateways are the radios and phones that carry the three public channels to the server: phones running the
EF Mesh app's phone uplink or the stock app's MQTT proxy, EF-firmware Wi-Fi nodes, and camp nodes on their
own logins (HANDOVER section 1).

- [ ] **Camp gateways**: each camp node is on the EF firmware, has its camp card's login, and is bound to its
      own gateway id (PREFLIGHT P20). A lost card or new node: `sudo efmesh-logins camp-rotate <name>`; a new
      gateway id: revoke, then add (RUNBOOK 3).
- [ ] **One real EF-firmware gateway with TLS verify** connects on 8884 and on `camp-mqtt.efmesh.com:443`
      (RUNBOOK 2 "Also do once"; PREFLIGHT P19). If it doesn't, check the node's clock first (TLS needs it).
- [ ] **Public gateways**: the broker sees traffic on the public root. After a few minutes,
      `sudo efmesh-compose logs --tail 50 efmesh-ingest` shows packets being counted (no node ids in the
      journal, PREFLIGHT P12).
- [ ] **Sonoran** (`s.efmesh.com`, behind Access, owner only) shows nodes under daily pseudonyms
      (PREFLIGHT P6, P15), and `journalctl -u efmesh-sonoran-cleanup` shows "ok" with no ALERT.

## D. Daily checks (each morning, and after any change)

- [ ] `sudo efmesh-compose ps`: every service up.
- [ ] `sudo efmesh-guard`: ok, right size, right wipe date (RUNBOOK 12).
- [ ] `systemctl list-timers 'efmesh*' certbot.timer`: wipe, backup, Sonoran cleanup and certbot timers active.
- [ ] `journalctl -u efmesh-wipe -u efmesh-backup --since today`: the wipe logs only "not due until 2027-07-28T00:00:00Z"; the
      daily backup (09:30 UTC) ran.
- [ ] `sudo efmesh-ban counters` and `sudo efmesh-ban list`: no ban storm. A ban list that keeps growing from
      one network is a shared NAT, not an attack: trust it for the day (`efmesh-ban trust`, RUNBOOK 5).
- [ ] `journalctl -k | grep -c efmesh-`: a few firewall lines a minute at most (PREFLIGHT P13).
- [ ] P6 spot check once a day: `device_metrics` count is 0 and `packet` port numbers are 3 and 4 only
      (PREFLIGHT P6 "By hand").
- [ ] After **any** config change: re-run the smoke test (RUNBOOK 2).

## E. Monitoring during the day

- **Kuma** pages the on-call operator when a wipe, backup, certificate or the stack fails
  (`sbin/efmesh-alert`). Every alert is also in the journal at priority err:
  `journalctl -p err --since -1h`.
- **The stack**: `sudo efmesh-compose ps`, `sudo efmesh-compose logs --tail 50 broker`.
- **Bans and floods**: RUNBOOK 5. A misbehaving camp: `efmesh-logins camp-revoke` (RUNBOOK 3), not a ban.
  Never `systemctl restart|reload nftables` while Docker is up; `efmesh-fw-reload` clears every ban.
- **Cut every connected session** (for example after a revoke): `sudo efmesh-compose restart broker`;
  gateways reconnect within seconds.
- **Organiser views** (`org.efmesh.com`, behind Access, if the owner turned the profile on): docs/ORGANISER.md.
  Never copy anything from them to a public page (PREFLIGHT P14).

## F. When something happens

| Event | Do | Detail |
|---|---|---|
| Deletion request | `efmesh_ingest.purge --node '!id'`; reply only through the channel used, with the owner's OK | RUNBOOK 7 |
| Public `efgw` login abused beyond bans | owner decision: rotate means rebuilding firmware, QR and site | RUNBOOK 4 |
| Box or credential compromised, promise found broken, or the owner orders it | `sudo efmesh-wipe --now --confirm 'WIPE EF MESH DATA'` | RUNBOOK 8 |
| Certificate trouble | `sudo efmesh-cert check`; renew early | RUNBOOK 9 |
| Stack won't start | `sudo efmesh-guard` says why; it refuses on any doubt | RUNBOOK 12 |

## G. Last day and after (end-of-festival wipe)

- [ ] **Last day (2027-06-27)**: nothing to do on the box. Collection runs until the wipe is due.
- [ ] Unhold Docker after EF days: `sudo apt-mark unhold docker.io containerd runc` (RUNBOOK 9), and reboot
      if `/var/run/reboot-required` asks.
- [ ] **2027-07-28 00:00 UTC**: ingest stops keeping anything and `efmesh-wipe.timer` runs within the hour
      (RUNBOOK 10 step 1).
- [ ] Check the wipe: `/var/lib/efmesh/state/WIPED` exists, `journalctl -u efmesh-wipe` says "verified",
      `docker volume ls` shows only the terrain and land-cover caches. `WIPE-FAILED`: fix it and run
      `sudo efmesh-wipe --now --confirm 'WIPE EF MESH DATA'` (RUNBOOK 8, 11).
- [ ] Take **no snapshot** at any point (RUNBOOK 10 step 4).
- [ ] Year-round OVH box: keep it, stack stays stopped until the owner sets the next `FESTIVAL_END`
      (RUNBOOK 11). Vultr or ending the service: destroy the box, release the IP, delete DNS records, tunnel
      and Access app (RUNBOOK 10 steps 4-5).
- [ ] Revoke the camp logins and archive the 1Password items (RUNBOOK 10 step 6).
- [ ] Public report: only totals already published or approved by the owner (RUNBOOK 10 step 2).
- [ ] Note the wipe and teardown, with dates, in the project log (RUNBOOK 10 step 7).
