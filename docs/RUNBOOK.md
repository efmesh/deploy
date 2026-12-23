# EF Mesh 2027 runbook

**Who does what:**
- **owner decides** the server and provider purchase, the DNS changes, the auth method for `s.`, the dates, and
  anything that contacts people.
- **The operator** (whoever owner has asked to run the deploy, on his yes) runs the commands.

Run every command on the VPS as `efops` with `sudo` unless the section says "operator machine" or "bot host".

Dates used below (owner to confirm):
- EF runs June 24-27, 2027 (last day **2027-06-27**).
- The wipe is due **2027-07-28 00:00 UTC**.
- The box lives about **May 1 to July 31**.

---

## 1. Deploy

**Step 0 (owner):** approve the provider and size (docs/COST.md), the auth method (docs/DNS.md) and the dates.

**Step 1: create the box (Vultr; docs/PROVIDERS.md for the others).**
1. Create a Firewall Group `efmesh`:
   - accept TCP 22, 80, 443, 8883 and 8884, plus ICMP, from anywhere, on v4 and v6;
   - nothing else.
2. Create a Reserved IP (IPv4) in **Chicago (ORD)**.
3. Deploy a Cloud Compute instance:
   - Regular Performance `vc2-4c-8gb`, region ORD, Ubuntu 24.04 x64;
   - IPv6 on;
   - auto backups **off**;
   - attach the Reserved IP and the Firewall Group;
   - hostname `efmesh-ef27`.
4. Cloud-Init User-Data: paste `cloud-init/user-data.yaml` after replacing the two `REPLACE_` lines with the
   operator's and the bot host's SSH **public** keys. Do this in the provider form, never in a committed file.
5. DNS (docs/DNS.md): create the A/AAAA records for `mqtt` and `camp-mqtt` (DNS only), then wait one TTL.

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
- `/etc/efmesh/festival.env`: `FESTIVAL_END=2027-06-27`, once owner confirms.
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

Use it when the box or a credential is compromised, owner orders it, or a promise is found broken.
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
- Vultr DDoS protection on for June (docs/COST.md).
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
4. Destroy the instance at the provider. **Take no snapshot**: a snapshot taken before the wipe would carry raw
   data, and after it there is nothing worth keeping, because cloud-init rebuilds the box.
5. Release the Reserved IP (it bills while held). Delete the `mqtt`, `camp-mqtt` and `s` DNS records. Delete the
   tunnel and the Access application.
6. Revoke the camp logins (they die with the box) and archive the 1Password items. Keep the age identity only
   if a backup is kept.
7. Note the teardown, with the date, in the project log.

## 11. New season (or collecting again after a wipe)

On a new box, follow section 1. On the same box:
- remove `/var/lib/efmesh/state/WIPED` only with the owner's OK;
- set the new `FESTIVAL_END`;
- `systemctl enable --now efmesh-stack`.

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
