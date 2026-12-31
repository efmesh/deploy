# EF Mesh 2027 runbook

**Who does what:**
- **The owner decides** the server and provider purchase, the DNS changes, the auth method for `s.`, the dates, and
  anything that contacts people.
- **The operator** (whoever the owner has asked to run the deploy, on the owner's yes) runs the commands.

Run every command on the VPS as `efops` with `sudo` unless the section says "operator machine" or "bot host".

Dates used below (owner to confirm):
- EF runs June 24-27, 2027 (last day **2027-06-27**).
- The wipe is due **2027-07-28 00:00 UTC**.
- The box: **one OVHcloud US VPS-3 (size `yearround`) all year** (primary plan since 2026-12-23). On the Vultr
  alternative it lives about May 1 to July 31, with an optional off-season box (section 13).

During the festival week, work from the checklist in [FESTIVAL-DAY.md](FESTIVAL-DAY.md): arrival, gateways
up, daily checks, monitoring and the end-of-festival wipe, each line pointing back to a section here.

---

## 1. Deploy

**Step 0 (owner):** approve the provider and size (docs/COST.md), the auth method (docs/DNS.md) and the dates.

**Step 1: create the box.**

*OVHcloud US VPS-3 (primary; docs/PROVIDERS.md "OVHcloud US" has the detail):*
1. Order a VPS-3 in a US location with Ubuntu 24.04. **Turn off or decline the included weekly backup**, and
   check that none is listed; if it can't be turned off, stop and raise it with the owner (PROVIDERS step 2).
2. Edge Network Firewall on the VPS's IPv4 with the rules in PROVIDERS step 3 (ends with DENY all). IPv6 has
   no edge firewall: the box's nftables is the filter there.
3. User-data: if the order form takes it, paste the yearround file with the keys filled in. Otherwise (the
   expected case) use **"No user-data at the provider"** below, then continue with step 5 here.
4. No Reserved IP: the VPS's own IPv4 is the address all year. Check IPv6 (PROVIDERS step 6) before any AAAA.

*Vultr (alternative):*
1. Create a Firewall Group `efmesh`:
   - accept TCP 22, 80, 443, 8883 and 8884, plus ICMP, from anywhere, on v4 and v6;
   - nothing else.
2. Create a Reserved IP (IPv4) in **Chicago (ORD)**.
3. Deploy a Cloud Compute instance:
   - Regular Performance, region ORD, Ubuntu 24.04 x64, plan by size (docs/COST.md "Two sizes"):
     `vc2-2c-4gb` off-season (hostname `efmesh-offseason`) or `vc2-4c-8gb` May-July (hostname `efmesh-ef27`);
   - IPv6 on;
   - auto backups **off**;
   - attach the Reserved IP and the Firewall Group.
4. Cloud-Init User-Data: paste the size's file, `cloud-init/user-data.offseason.yaml` (4 GB),
   `user-data.offseason-2gb.yaml` (2 GB) or `user-data.yaml` (festival, 8 GB), after replacing the two
   `REPLACE_` lines with the operator's and the bot host's SSH **public** keys. Do this in the provider form,
   never in a committed file. It writes `/etc/efmesh/size`; bootstrap copies it into stack.env as `EFMESH_SIZE`.
5. DNS (docs/DNS.md), either provider: create the A/AAAA records for `mqtt` and `camp-mqtt` (DNS only), then wait one TTL.

**No user-data at the provider: `sbin/efmesh-provision-ssh` (operator machine).** For a fresh Ubuntu 24.04
box that came up with the provider's own image and default user (OVH: assumed `ubuntu`, with your SSH key or
the login OVH sent). Dry run unless `--execute`.
```
ssh ubuntu@<box ipv4>      # once by hand: compare the host key fingerprint with the provider console
P="sbin/efmesh-provision-ssh --host ubuntu@<box ipv4> --size yearround --operator-pubkey ~/.ssh/efops.pub --bot-pubkey <bot host .pub>"
$P                          # dry run: prints every command, runs nothing
$P --execute                # seeds, reboots, waits up to 30 min (--timeout) for CLOUD-INIT-DONE
```
How it works (cloud-init's NoCloud datasource, the method cloud-init documents for re-running itself):
- it copies the size's rendered user-data, with the two public keys filled in, to
  `/var/lib/cloud/seed/nocloud/user-data`, and a `meta-data` with a **new `instance-id`** (cloud-init treats a
  new instance id as a first boot);
- it writes `/etc/cloud/cloud.cfg.d/99-efmesh-nocloud.cfg`: `datasource_list: [ NoCloud, None ]`, so ds-identify
  takes NoCloud without probing the provider; `network: {config: disabled}`, so the provider's netplan (IPv6
  included) is left as it is; `ssh_deletekeys: false`, so the host key you just verified stays;
- `cloud-init schema` on the seeded file, then `cloud-init clean --logs --reboot`; `clean` keeps
  `/var/lib/cloud/seed`;
- after the reboot cloud-init runs our user-data as a first boot: efops and efbot, SSH hardening (only those two
  may log in from then on), packages, firewall, Docker, `/etc/efmesh/CLOUD-INIT-DONE`. The script waits for it
  as efops, checks `cloud-init status` and that `cloud-id` says `nocloud`, then locks the provider's default
  user.
- **Never delete `/var/lib/cloud/seed/nocloud`**: without it, the `[NoCloud, None]` list makes the next boot fall
  back to the None datasource, a new instance id and an empty config.

Sources, read 2026-12-23: `https://docs.cloud-init.io/en/latest/reference/datasources/nocloud.html` (user-data
and meta-data both required, meta-data needs an instance-id, a changed instance-id means a fresh start);
`https://docs.cloud-init.io/en/latest/howto/rerun_cloud_init.html` (`cloud-init clean --logs --reboot`, "as if
cloud-init never ran"); `https://docs.cloud-init.io/en/latest/reference/network-config.html` (`network: {config:
disabled}` in cloud.cfg.d); `https://docs.cloud-init.io/en/latest/reference/modules.html` (`ssh_deletekeys`,
default true; omitting `default` from `users` skips the default user); cloud-init's source,
`tools/ds-identify` (checks `/var/lib/cloud/seed/nocloud` for meta-data and user-data; a list of one datasource
plus None is used as is) and `cloudinit/cmd/clean.py` (keeps `seed/` unless `--seed`). **Not yet run on a real
OVH box**: watch the first run in the OVH console (KVM) in case the reboot or the network does something else.

**Step 2: copy the code (operator machine).** The VPS has no access to our git remotes; we ship git bundles.
```
for r in deploy stack broker ingest; do git -C ~/code/efmesh-$r bundle create /tmp/efmesh-$r.bundle HEAD; done
scp /tmp/efmesh-*.bundle efops@mqtt.efmesh.com:/tmp/
ssh efops@mqtt.efmesh.com 'for r in deploy stack broker ingest; do sudo git clone -q /tmp/efmesh-$r.bundle /opt/efmesh/$r; done; rm /tmp/efmesh-*.bundle'
```
Verify the host key fingerprint against the provider console on first connect.

**Step 3: bootstrap.** `sudo /opt/efmesh/deploy/bootstrap/bootstrap.sh`. It:
- installs the host config;
- `nft -c`s and loads the base and broker tables;
- installs the scripts and units;
- runs `efmesh-secrets-init`, which runs efmesh-stack's `init.py --mode prod` once, then hardens the result;
- enables the wipe and backup timers.

It never starts the stack.

**Step 4: fill in by hand**, using `sudoedit`, never `echo` on a command line:
- `/etc/efmesh/festival.env`: `FESTIVAL_END=2027-06-27`, once the owner confirms.
- `/etc/efmesh/acme.email`: the ACME contact (an EF Mesh address, never the owner's personal one).
- `/etc/efmesh/backup.recipient`: the age **public** recipient. The matching identity stays in 1Password.
- `/etc/efmesh/stages/stages.geojson`: GPS-walked stage polygons.
- `/etc/efmesh/stack.env`: pin `CLOUDFLARED_TAG`.
- `/etc/efmesh/secrets/secrets/cloudflared.token`: copy from 1Password with
  `op read 'op://EF Mesh/<item id>/credential' | sudo tee <path> >/dev/null`, then `sudo efmesh-secrets-init`
  to fix modes. `tee` to a file is fine; never paste the value into the command.

**Step 5: certificate.**
```
sudo efmesh-cert issue    # RSA, --preferred-chain "ISRG Root X1"; refuses until DNS points here
sudo efmesh-cert check    # verifies 8883/8884/443 against ISRG Root X1 only (after the stack is up)
```

**Step 6: pre-flight.** Work through docs/PREFLIGHT.md. Every line must be green or explicitly waived by the owner.

**Step 7: start.**
```
sudo systemctl enable --now efmesh-stack.service    # efmesh-guard runs first and refuses on any doubt
sudo efmesh-compose ps
```

**Step 8: verify.** Run section 2.

## 2. Verify (smoke test)

1. Make a throwaway camp. Its card goes to a file because you need the password in a second file:
   ```
   sudo efmesh-logins camp-add smoketest --gateway '!0000beef' --card-file /root/cards/smoketest.txt
   ```
2. Copy the password line into `~/efmesh/smoketest.pw` (0600) on the operator machine. Get the public password
   from 1Password into `~/efmesh/efgw.pw` (0600).
3. Run, on the operator machine:
   ```
   test/smoke.sh --efgw-pw-file ~/efmesh/efgw.pw --camp camp-smoketest --camp-gw '!0000beef' --camp-pw-file ~/efmesh/smoketest.pw
   ssh efops@mqtt.efmesh.com sudo /opt/efmesh/deploy/test/smoke.sh --on-host
   ```
4. Clean up:
   ```
   sudo efmesh-logins camp-revoke smoketest; sudo shred -u /root/cards/smoketest.txt
   shred -u ~/efmesh/smoketest.pw
   ```

The smoke test checks:
- DNS;
- TLS on all three entry points chains to ISRG Root X1 with an RSA leaf;
- efgw may publish only the 3 topics, cannot subscribe, and is refused on 8884;
- anonymous is refused;
- the camp works on 8884 and on 443/SNI, is bound to its gateway id, and is refused on 8883;
- internal ports are closed from outside;
- Sonoran requires auth;
- no busy or organiser data at any public URL.

With `--on-host` it also checks:
- the guard passes and the timers are active;
- a positive broker control;
- the status endpoint is loopback-only and requires its token;
- secret modes;
- the ingest volume is mounted only into ingest;
- the organiser export volume (heat.json) only into ingest and the organiser server;
- no node ids in the journal.

Also do once, on the real box, things the local tests could not prove:
- `journalctl -k | grep efmesh-` shows rate-limited ban lines only;
- mosquitto's warning lines carry no client ids or addresses (`efmesh-compose logs broker`);
- one real EF-firmware gateway with TLS verify connects on 8884 and on `camp-mqtt.efmesh.com:443`, from a
  Starlink dish and from two US carriers.

## 3. Camps

| Task | Command |
|---|---|
| Add | `sudo efmesh-logins camp-add <name> --gateway '!a1b2c3d4' [--gateway ...]`. The card shows once on your terminal; copy it onto the camp's card |
| Lost card or new node | `sudo efmesh-logins camp-rotate <name>`. A new gateway id means revoke, then add |
| Remove | `sudo efmesh-logins camp-revoke <name>` |
| List | `sudo efmesh-logins camp-list` (names and ids only) |
| Cut a connected session now | `sudo efmesh-compose restart broker` (every gateway reconnects within seconds) |

Never re-run efmesh-stack's `init.py` on the VPS. It rewrites `acl` and `passwd-camp`, and every camp would be
locked out. `efmesh-guard` refuses to start if the camp count drops.

## 4. Rotate the public password (efgw)

Do this only if the public login is abused in a way per-IP limits and bans can't handle. It is public by design.
**Every gateway on the old password stops uploading** until it gets the new one: the EF firmware has it
baked in, so that means a firmware rebuild and reflash, plus the QR, `ef27.yaml` and the site. That is an owner
decision with a site push.
```
sudo efmesh-logins rotate-public     # shows the new password on your terminal once; store it in 1Password
```
Then rebuild the EF firmware (`USERPREFS` MQTT password) and update the site and QR (each push is the owner's OK).
Camps are unaffected: they use their own logins.

## 5. Ban and unban

The per-IP limits ban automatically for 1 h (8883: connect loops and floods; 8884: its own sets). Port 443
never bans, by design (shared NATs).

| Task | Command |
|---|---|
| List bans | `sudo efmesh-ban list` |
| Ban | `sudo efmesh-ban add 203.0.113.7 24h` (add `--camp` for 8884; IPv6 bans the /64) |
| Unban | `sudo efmesh-ban del 203.0.113.7` (`--camp` for 8884) |
| Unban everyone | `sudo efmesh-ban flush` |
| Never limit (ops) | `sudo efmesh-ban trust 198.51.100.10`. Runtime only: add it to `trusted4` in the ruleset to persist |
| Drop counters | `sudo efmesh-ban counters` |

A misbehaving **camp** is better handled with `efmesh-logins camp-revoke`. Reloading the firewall
(`efmesh-fw-reload`) clears all bans. Never run `systemctl restart|reload nftables` while Docker is up.

## 6. Pause the busy bot (bot host)

On the bot host (on site, the bot node on USB):
```
sudo efmesh-bot-pause            # kill file: replies stop at once, and it won't start while the file exists
sudo efmesh-bot-pause status
sudo efmesh-bot-pause resume
```
If the bot host can't be reached, unplug the bot node.

Cutting the VPS side (stopping efmesh-ingest, or efbot's tunnel) is **not** a pause: the bot keeps answering
"crowd data is offline", which still transmits.

## 7. Deletion request (privacy page)

The request comes in through the contact on the MQTT page (EF-5, still open with the owner).
```
sudo efmesh-compose exec -T efmesh-ingest python -m efmesh_ingest.purge \
     --db /var/lib/efmesh/efmesh.db --node '!a1b2c3d4' --festival-end 2027-06-27
```
This is safe while ingest runs. The CLI records the request; the running ingest deletes at its next flush
(`--flush-seconds`) and drops that node's packets until festival end + 30 days (efmesh-ingest README).

**Sonoran too:** until PREFLIGHT P6 is resolved, Sonoran may hold rows for that node id. Delete them as the
stack's README says, or the "we delete every row" promise is broken.

Reply to the person only through the channel they used, and only with the owner's OK (outbound contact).

## 8. Emergency wipe

Use it when the box or a credential is compromised, the owner orders it, or a promise is found broken.
```
sudo efmesh-wipe --now --confirm 'WIPE EF MESH DATA'
```
It:
- stops the stack;
- row-wipes the ingest DB;
- removes every data volume except the public terrain caches;
- vacuums the journal;
- verifies.

On success it writes `WIPED` and disables the stack. On any failure it writes `WIPE-FAILED`, leaves the stack
stopped and alerts.

Then decide with the owner whether to also destroy the box (section 10). To collect again the same season, see
section 11.

If `efmesh-wipe` itself can't run (Docker broken): `systemctl stop efmesh-stack`, then destroy the instance at the
provider. Destroying the disk is the wipe of last resort.

## 9. Festival freeze (from about June 17)

- `sudo apt-mark hold docker.io containerd runc`, so Docker can't restart every container mid-festival.
  Unhold after.
- Unattended security upgrades keep running, with no automatic reboot. Check `/var/run/reboot-required` and
  reboot by hand only outside EF days.
- DDoS: OVH includes it, always on (nothing to do). On the Vultr alternative, turn its DDoS protection on for
  June (docs/COST.md).
- `efmesh-cert check` and `systemctl list-timers 'efmesh*' certbot.timer`. The certificate must not expire
  between June 15 and July 5. Renew early with `certbot renew --force-renewal` if needed.

## 10. After the festival (teardown)

1. **July 28, 00:00 UTC**: the ingest stops keeping anything, and `efmesh-wipe.timer` runs within the hour.
   Check that `/var/lib/efmesh/state/WIPED` exists and `efmesh-wipe` logged "verified". If it shows
   `WIPE-FAILED`, fix it and run `sudo efmesh-wipe --now --confirm 'WIPE EF MESH DATA'`.
2. Public report of totals: only aggregates already published or approved by the owner. Nothing from the box after
   the wipe.
3. Copy the last config backup off the box if wanted for 2028 (`efmesh-backup --print-latest`, scp). It holds no
   node data.
4. **Year-round OVH box: keep it** and skip steps 4-5. Go to section 11 "One year-round box after the wipe".
   Vultr, or ending the service: destroy the instance at the provider. **Take no snapshot**: a snapshot taken before the wipe would carry raw
   data, and after it there is nothing worth keeping, because cloud-init rebuilds the box.
5. Vultr: release the Reserved IP (it bills while held). Delete the `mqtt`, `camp-mqtt` and `s` DNS records. Delete the
   tunnel and the Access application.
6. Revoke the camp logins (they die with the box) and archive the 1Password items. Keep the age identity only
   if a backup is kept.
7. Note the teardown, with the date, in the project log.

## 11. New season (or collecting again after a wipe)

On a new box, follow section 1. On the same box:
- remove `/var/lib/efmesh/state/WIPED` only with the owner's OK;
- set the new `FESTIVAL_END`;
- `systemctl enable --now efmesh-stack`.

### One year-round box after the wipe (OVH, size `yearround`)

The festival-end wipe runs on schedule on the year-round box too; the size profile changes nothing about it
(`test/validate.sh` checks the yearround model is the festival's except for sizing, and runs the guard and
the wipe's due check with it). What happens on **2027-07-28 00:00 UTC**:
- efmesh-ingest stops keeping anything; within the hour `efmesh-wipe.timer` stops the stack, removes every
  data volume, verifies, writes `WIPED` and **disables** `efmesh-stack.service`.
- The box stays up with no node data: OS, `/etc/efmesh` (config, secrets, certificate), the public terrain
  caches. certbot keeps renewing (standalone on :80; it needs no stack), and the config backup timer keeps
  running. The wipe timer then only logs "already wiped" each hour (no alert), and the Sonoran cleanup is
  skipped while the stack is down.
- **efmesh-guard refuses to start** while `WIPED` exists and while `FESTIVAL_END` is the past date, so gateways
  and test nodes get a refused connection on 8883/8884 until the next season starts. Nothing is collected in
  that gap. That gap is the gap noted in docs/COST.md.

What the operator does, in order:
1. Check the wipe: `/var/lib/efmesh/state/WIPED` exists, `journalctl -u efmesh-wipe` says "verified",
   `docker volume ls` shows only the terrain and land-cover caches. If `WIPE-FAILED`: section 8.
2. Confirm the OVH backup is still off (docs/PROVIDERS.md step 2): no backup listed.
3. Wait for **the owner to confirm the next festival's last day** (and the OK to collect again). Until then, leave
   the stack stopped. Do not invent a date: `FESTIVAL_END` decides when the next wipe is due.
4. Then, on the same box (no rebuild, no box move): `sudoedit /etc/efmesh/festival.env` (new `FESTIVAL_END`),
   `sudo rm /var/lib/efmesh/state/WIPED`, `sudo efmesh-guard` (must say `ok: size yearround, wipe due ...`),
   `sudo systemctl enable --now efmesh-stack`, then section 2 (smoke test). The stack starts with empty
   databases; the camp logins, the efgw login and the certificate are unchanged.
5. If the year's firmware or Sonoran pin changed, update the code first (section 1 step 2, then
   `bootstrap.sh`, which never starts the stack).

The owner's decision, not the operator's: whether the server should accept test nodes between the wipe and the
day the next date is known. The only way to do that would be to set a provisional `FESTIVAL_END`; the hourly
30-day purge would still apply, but the date drives the wipe and the published promises, so it is the owner's call.

## 12. Everyday commands

```
sudo efmesh-compose ps | logs --tail 50 broker | restart efmesh-ingest
sudo efmesh-guard                         # why would/won't the stack start?
systemctl list-timers 'efmesh*' certbot.timer
sudo efmesh-ban counters
journalctl -u efmesh-wipe -u efmesh-backup --since today
```
Alerts (failed wipe, backup, cert or stack) go to the journal at priority err and, if configured, to Kuma
(which pages the operator on call). They never send texts.

## 13. Change box size (off-season 4 GB <-> festival 8 GB)

**Vultr alternative only.** The OVH year-round box (`yearround`) never changes size. `efmesh-migrate` also
moves to a new box of the same size (for example a replacement OVH VPS with new addresses: there is no
Reserved IP to move, so update the A and AAAA records instead, docs/PROVIDERS.md step 5).

Vultr can upgrade a plan in place but not downgrade it, so both directions build a **new box** from the
size's cloud-init file, move the config and the Reserved IPv4, then wipe and delete the old box. The same
steps go up (about May 1) and down (after the July wipe). `sbin/efmesh-migrate` runs them from the operator
machine over SSH. It is a **dry run unless `--execute`** is given, and it never calls a cloud or DNS API:
the IP move, the DNS change and the destroy are done by a human in the console.

```
efmesh-migrate --size festival plan                 # the whole procedure, for this size
M="efmesh-migrate --old efops@<old box addr> --new efops@<new box addr> --size festival"
$M prepare                                          # dry run: shows every command
$M prepare   --execute --age-identity <(op read 'op://EF Mesh/<backup identity item>/identity')
$M stop-old  --execute                              # outage starts
#   HUMAN: Reserved IPv4 -> new instance; AAAA of mqtt + camp-mqtt -> new box's IPv6; wait one TTL
$M start-new --execute -- --efgw-pw-file ~/efmesh/efgw.pw --camp camp-smoketest --camp-gw '!0000beef' --camp-pw-file ~/efmesh/smoketest.pw
$M retire    --execute                              # only after start-new passed
#   HUMAN: destroy the old instance (no snapshot); drop its host key from known_hosts
```
Use each box's own address for `--old`/`--new`, never `mqtt.efmesh.com`, which moves. After the IP move,
reach the old box by its IPv6 or its console (whether Vultr leaves it an IPv4 is not verified).

What each phase does:
1. **Human, first:** create the new box (section 1 step 1, size's user-data, **no Reserved IP yet**), and
   copy the code (section 1 step 2) at the **same commits** as the old box. Do not run bootstrap.
2. **prepare** (old box keeps serving): checks the new box is fresh and of the size asked; carries
   `efgw.pw` (the public gateway login: a new one would cut off every gateway), `status.token` (bot host),
   `cloudflared.token` and `kuma_push_url` old -> new through an SSH pipe, before bootstrap, so init.py
   keeps them; runs bootstrap; makes a fresh `efmesh-backup` on the old box, decrypts it on the operator
   machine and pipes it into `efmesh-backup --restore SIZE` on the new box (allowlist only; it sets
   `EFMESH_SIZE` and drops sizing keys from the old stack.env); re-hardens modes. The guard then refuses only
   for the missing certificate. Every other credential (database, ingest and Sonoran logins) is new.
3. **stop-old:** `systemctl disable --now efmesh-stack` on the old box. Its certificate stays valid, which
   is what makes a rollback cheap.
4. **Human:** move the Reserved IPv4 to the new instance. Check `ip -4 addr` on the new box shows it; if not,
   add it as Vultr's reserved-IP docs say (netplan; not verified here). Point the AAAA records of `mqtt` and
   `camp-mqtt` at the new box's IPv6 (or delete them for the move). The A records name the Reserved IP and
   stay.
5. **start-new:** `efmesh-cert issue` (refuses while an A or AAAA record still names another box), then the
   stack, then `efmesh-cert check` and `smoke.sh --on-host`, then the smoke test from the operator machine.
6. **Rollback** if start-new fails: move the IP and AAAA back, `sudo systemctl enable --now efmesh-stack` on
   the old box.
7. **retire:** `efmesh-wipe --now` on the old box and a check for `WIPED`, then a human destroys it.

**MQTT TLS order.** The firmware trusts ISRG Root X1 only and checks the name, so any valid Let's Encrypt
certificate for `mqtt.efmesh.com` works on either box, and the new box gets its own (no TLS key ever leaves
a box). The order above means a gateway never meets an invalid certificate: the new box cannot serve before
it has one (efmesh-guard refuses without it, and efmesh-secrets-init deletes the stack's self-signed test
certificates), and certbot can only issue once the IP and AAAA point at the new box. During the outage
(minutes: IP move, one TTL, issuance) gateways get a refused connection and retry. From then on certbot
renews on the new box (`certbot.timer`). Let's Encrypt allows 5 duplicate certificates for the same names a
week: keep moves under that.

**Node data does not move.** Backups never hold it (section 10, `efmesh-backup`), so the new box starts
empty. That costs little: efmesh-ingest keeps 30 days and Sonoran 1 day, and off-season traffic is a few test
nodes, so at most a month of test-node counts is left behind, and the old box's copy is wiped before it is
destroyed. The privacy settings are the same in every size (`test/validate.sh` compares the merged compose
models), including the festival-end wipe.

**The festival-end wipe still decides the season.** `FESTIVAL_END` moves with the config. Going up in May
keeps the date; the wipe runs on the festival box on July 28. Going down after that is a **new season**
(section 11): the restored `festival.env` holds the past date, so efmesh-guard refuses to start until the
next festival's last day is set, with the owner's OK. Until then there is no off-season server.
