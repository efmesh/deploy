# Secrets layout

Rules:
- Every credential sits in a **file** under `/etc/efmesh/secrets`, mode **0600**, with the directories at **0700**.
  The one exception is `certs/`, which is 0711 so containers can enter it.
- Credentials are never in argv, environment variables, logs, git or chat.
- `efmesh-guard` refuses to start the stack if any file under it is not 0600 (or 0400).
- Source of truth for anything a human needs again: **1Password, vault "EF Mesh"**. Store items by ID and
  read them with `op` (never print fields to a transcript).

`/etc/efmesh/secrets` **is** efmesh-stack's `.run/` directory: `/opt/efmesh/stack/.run` is a symlink to it.
So the layout below is the stack's own (`scripts/init.py`).

| Path under /etc/efmesh/secrets | What | Owner (uid) | Made by | Also in |
|---|---|---|---|---|
| `broker/passwd` | mosquitto hashes for port 8883: `efgw`, `ingest`, `sonoran` | 1883 (mosquitto) | stack init.py, `efmesh-logins fit-public` (first install), `rotate-public` | |
| `broker/passwd-camp` | hashes for camp logins (8884 and 443 to 8885) | 1883 | `efmesh-logins camp-add/rotate/revoke` | encrypted config backup |
| `broker/acl` | ACL: efgw write-only to 3 topics; ingest/sonoran read; one block per camp bound to its gateway ids | 1883 | stack init.py, then `efmesh-logins` | encrypted config backup |
| `broker/mosquitto.conf` | efmesh-broker's config, byte for byte | 1883 | stack init.py | |
| `secrets/efgw.pw` | the **public** gateway password (it ships in the EF firmware, QR and ef27.yaml); at most 31 bytes, a radio's limit | root | stack init.py, then `efmesh-logins fit-public` (first install: init.py's is 32), `rotate-public` | 1Password |
| `secrets/ingest.pw` | ingest's broker login | 10001 (ingest) | stack init.py | |
| `secrets/sonoran.pw` | Sonoran's read-only broker login | root | stack init.py | (inside sonoran.env too) |
| `secrets/status.token` | bot to ingest status endpoint token (Bearer, at least 16 chars) | 10001 | stack init.py | bot host: `/etc/efmesh/secrets/status.token` |
| `secrets/postgres_password.pw`, `azmsh_*_password.pw` | TimescaleDB superuser and 3 role passwords | root | stack init.py | |
| `sonoran.env` | Sonoran env_file: DB DSNs, role passwords, MQTT login, channel keys (published PSKs), retention, feature switches | root | stack init.py (from `config/sonoran/sonoran.env.in`) | |
| `secrets/cloudflared.token` | Cloudflare Tunnel token for s.efmesh.com | 65532 (cloudflared) | **by hand** from 1Password | 1Password |
| `secrets/kuma_push_url` | optional Kuma push URL for alerts (the URL carries a token) | root | by hand | 1Password |
| `certs/server.crt`, `server.key` | Let's Encrypt **RSA** cert, SANs mqtt + camp-mqtt, chain to ISRG Root X1 | 1883 | `efmesh-cert deploy` | re-issued, never backed up |
| `certs/site.crt`, `site.key` | same cert, for the default site behind 443 | root | `efmesh-cert deploy` | |

Outside the secrets directory: `/etc/letsencrypt/` (certbot's own copy, root 0700); `/etc/efmesh/backup.recipient`
(an age **public** recipient, not secret); `/etc/efmesh/acme.email`.

## What is memory-only (never a file)

- **The HMAC day keys** behind node pseudonyms. Each is 32 random bytes, rotated at 06:00 EF time, with the previous
  key kept for 15 minutes.
- **The keyed digest/dedupe key** in efmesh-ingest.

Both are made when the ingest process starts and live only in its memory; there is no flag or file for them. A
restart makes new ones, so old rows become unlinkable and are deleted at start (efmesh-ingest README "Node
pseudonyms").

`efmesh-guard` refuses to start if any file named like `*hmac*`, `*day_key*` or `*daykey*` exists under
`/etc/efmesh` or `/var/lib/efmesh`.

## Camp logins and the one-time card

```
sudo efmesh-logins camp-add sherwood --gateway '!a1b2c3d4'
```
- The password is generated (about 99 bits, phone-friendly), hashed in mosquitto's PBKDF2-SHA512 format
  in-process, and written only as a hash to `passwd-camp`.
- The ACL gets a block that binds the login to its gateway id(s) on the 3 channels under `msh/EFT`.
- mosquitto is SIGHUPed, which reloads passwd and acl with nobody disconnected.
- The **card is written to `/dev/tty` only**: address `mqtt.efmesh.com:8884`, fallback `camp-mqtt.efmesh.com:443`,
  username, password, TLS on, root `msh/EFT`, uplink and downlink settings. It never goes to stdout or stderr, so
  `| tee`, `script` or journald can't catch it. The tool refuses before changing anything if there is no terminal.
- With `--card-file /root/cards/<name>.txt` it writes a new 0600 file instead, for printing. Shred it afterwards.
- Plain-text camp passwords are stored nowhere. A lost card means `efmesh-logins camp-rotate <name>`.

## Bot host (the on-site machine with the bot node on USB)

| Path | What | Mode |
|---|---|---|
| `/etc/efmesh/secrets/status.token` | copy of the VPS's `secrets/status.token` | 0600 efbot |
| `/etc/efmesh/secrets/bot-tunnel` | SSH identity for the tunnel (ed25519, generated on the bot host) | 0600 efbot |
| `/etc/efmesh/bot/known_hosts` | the VPS host key, pinned (StrictHostKeyChecking=yes) | 0644 |
| `/etc/efmesh/bot/config.json` | efmesh-setup `bot/config.sample.json` with `serialDevice: /dev/efmesh-bot`, `statusTokenFile` as above | 0640 root:efbot |

On the VPS, the bot host's **public** key goes in `efbot`'s authorized_keys (cloud-init placeholder) with
`restrict,port-forwarding,permitopen="127.0.0.1:8787",command="/usr/sbin/nologin"`. A stolen bot-host credential
can therefore reach the status endpoint (busy levels and "heard N min ago" for a node number) and nothing else.

## Rotation summary

| Credential | Rotate with | Effect |
|---|---|---|
| efgw (public) | `efmesh-logins rotate-public` | every gateway on the old password stops uploading until reflashed or reconfigured (RUNBOOK) |
| camp | `efmesh-logins camp-rotate <name>` | that camp needs its new card; a broker restart cuts sessions that are still connected |
| status token | new random value into both files, then restart efmesh-ingest and efmesh-bot | brief bot "offline" replies |
| DB, Sonoran | rebuild only (seasonal box) | |
| cloudflared | Cloudflare dashboard, then replace the file and `efmesh-compose up -d cloudflared` | |
| TLS | certbot.timer (automatic); `efmesh-cert issue` by hand | broker restarts, gateways reconnect |
