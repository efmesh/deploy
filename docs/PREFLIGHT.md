# Pre-flight checklist: every privacy promise mapped to a check

Run this before `systemctl enable --now efmesh-stack` and again before EF week. Each line needs **PASS** or a
written waiver from the owner. "Auto" means `test/smoke.sh` or `efmesh-guard` already checks it; the rest are by hand.

The promises are quoted from efmesh-site `draft/ef27` `docs/docs/2027/mqtt.md` and PLAN v4 sections 5, 6 and 10.

| # | Promise (site / plan) | Check | How | State on 12-22 |
|---|---|---|---|---|
| P1 | "Your squad channel never reaches us." Only MediumFast, forest-chat and Weather | broker ACL lets efgw write only those 3 topics. Ingest allowlist | auto: smoke "efgw denied: my-squad", "json", "map". `grep -c '^topic write' /etc/efmesh/secrets/broker/acl` | ACL tested locally (efmesh-broker 27/27) |
| P2 | "Private DMs (lock icon): our server refuses them" | no ACL entry for `msh/EF/2/e/PKI/+`. Ingest drops PKI | auto: smoke "efgw denied: msh/EF/2/e/PKI" (efgw and camp) | tested locally |
| P3 | "If your node didn't say OK to MQTT, it is skipped" | ingest drops packets without the `Data.bitfield` OK bit | efmesh-ingest `tests/test_hardening.py` + `tests/e2e` | PASS in repo |
| P4 | "The server: about 90 m. Never your exact spot" | ingest caps stored cells at 19 bits | efmesh-ingest `config.max_precision_bits = 19` + the DB `cell_bits` CHECK | PASS in repo |
| P5 | "Under a name that changes every day, not your node ID" | ingest keys nodes by daily HMAC; key in memory only | auto: guard refuses any `*hmac*`/`*day_key*` file; ingest `test_m8_pseudonyms` | PASS for ingest |
| **P6** | **"What we don't keep: names, battery or health numbers, who can hear whom, any history of your locations"**, and P5 | Sonoran reads ONLY the sanitized root `msh/EFS` (option c, owner 12-22): efmesh-ingest `--sanitize-root EFS` forwards positions (<= 19 bits) and stripped NodeInfo only, under daily pseudonyms, decoded; opt-outs dropped. Sonoran retention at its 1-day minimum, plus `efmesh-sonoran-cleanup.timer` (30 min): nothing older than 24 h, no node unheard for 24 h; fails closed (no fresh stamp = no feed) | auto: smoke "sonoran login gets no raw msh/EF traffic", "efgw cannot write msh/EFS", timer active. By hand after 1 h of traffic: `efmesh-compose exec timescaledb psql -U postgres azmsh -c "select count(*) from device_metrics"` (0), `... "select distinct portnum from packet"` (3, 4 only), `journalctl -u efmesh-sonoran-cleanup` (ok, no ALERT) | **PASS locally** (efmesh-stack `make verify`, see below); open: a 1-day trail of 19-bit cells per daily pseudonym in Sonoran (see below) |
| P7 | "We never keep the text" | ingest stores counts only; Sonoran `STORE_TEXT_MESSAGES=false` | ingest schema has no payload column. `grep STORE_TEXT /etc/efmesh/secrets/sonoran.env` | PASS (ingest), config-only (Sonoran) |
| P8 | "For up to 6 hours: a short record of each packet" | ingest `packets` kept 6 h; purge runs hourly in-process | `efmesh-compose logs efmesh-ingest \| grep -i purge` hourly | PASS in repo (M5) |
| P9 | "Raw data is deleted 30 days after the festival" | (a) ingest `--festival-end` from festival.env; (b) `efmesh-wipe.timer` enabled; (c) guard refuses without a date or after it | auto: guard (date, timer); validate.sh guard logic; `systemctl list-timers efmesh-wipe.timer` | **needs the owner's date**; logic validated locally |
| P10 | Wipe covers **everything** | wipe removes every project volume except terrain/landcover caches: ingest_data, organiser_export, tsdb_data, meshgraph_data, coverage_cache. Sonoran dump service off | `docker volume ls --filter label=com.docker.compose.project=efmesh`: every volume not on the keep list holds node data or nothing | config validated (compose config: `backup`, `mesh-graph` off) |
| P11 | "We'll delete every row about that node … immediately" | ingest `purge --node` (RUNBOOK 7); the sanitizer drops the node from then on. Sonoran holds only today's pseudonym, which nothing on the box maps back to the id once the ingest process forgets it (memory only): its rows age out within 24 h | dry run on day 1 with a test node id, then count rows | ingest PASS; Sonoran: no id to delete by (pseudonyms), gone within 24 h |
| P12 | "Our MQTT server doesn't log [IPs]" | mosquitto `log_type error/warning` only; haproxy warnings only; no access logs | `efmesh-compose logs broker router site \| grep -E '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'` should return nothing but startup lines | config PASS; **check on the box once** |
| P13 | "The firewall writes blocked addresses to the system log (a few lines a minute)" | nft log lines capped at 6/min/reason; journald keeps at most 14 days and 400 MB | `journalctl -k \| grep -c efmesh-`; `cat /etc/systemd/journald.conf.d/efmesh.conf` | config PASS |
| P14 | "Nothing about stages or crowds is posted on our website" | busy JSON in the ingest volume only; the organiser heat export (`heat.json`, k >= 5, no ids) in its own `organiser_export` volume, read only by the organiser server (profile off); neither under any web root; status endpoint loopback + token; organiser pages only on org.efmesh.com behind Access (docs/ORGANISER.md); efmesh-site build refuses organiser files (efmesh-pages `test/public-guard.mjs`) | auto: smoke "not public: …busy.json/flow.json/flow.html/heat.html/heat.json", "organiser page requires auth" (`--org-url`); `--on-host` "ingest data volume mounted only into efmesh-ingest", "organiser export volume mounted only into efmesh-ingest and organiser", "status endpoint refuses without the token" | PASS in config |
| P15 | Sonoran (s.efmesh.com) is owner-only | Access application: the owner's email only; no inbound port | auto: smoke "Sonoran requires auth"; port 8000 closed from outside | **needs the owner's auth choice** |
| P16 | "We never sell your data" / no third parties | no outbound telemetry: TimescaleDB `telemetry_level=off` (stack override); Sonoran `MAP_TILE_URL`, `GEOCODE_URL` empty, `TERRAIN_ALLOW_DOWNLOAD=false`; cloudflared `--no-autoupdate`; no analytics on any page | `efmesh-compose config \| grep -E 'telemetry_level\|no-autoupdate'`; `grep -E '^(MAP_TILE_URL\|GEOCODE_URL\|TERRAIN_ALLOW_DOWNLOAD)=' sonoran.env` | config PASS |
| P17 | "We never use it to track individual people" | ingest keeps the latest cell only (no history); Sonoran keeps at most 24 h of 19-bit cells per daily pseudonym, and `/api/map/track` sits behind Access (owner only) | P5 + P6 + P10 | PASS locally, with the 24 h Sonoran trail disclosed (site wording) |
| P18 | Backups hold no raw node data | `efmesh-backup` allowlist; refuses denied members; refuses to write unencrypted; provider auto-backups and snapshots **off** while data exists | `age -d … \| tar -t` on the latest; provider console "Backups: disabled" (OVH: the VPS's Automated backup tab and Overview > Backup card list none and no option is active; if the included weekly backup can't be turned off, a blocker for the owner, docs/PROVIDERS.md step 2) | script PASS (lint); **check provider setting** |
| P19 | The EF firmware verifies the broker certificate (camp logins can't be MITM-collected) | RSA LE cert, chain to ISRG Root X1, SANs mqtt and camp-mqtt | auto: smoke TLS lines; `efmesh-cert check` | **bench a real EF gateway** (clock/NTP) |
| P20 | Camp logins are bound to their own gateway ids | ACL block per camp | auto: smoke "camp denied another gateway's id"; validate.sh against real mosquitto | PASS locally |
| P21 | Secrets 0600, nothing secret in argv or logs | guard modes; cards on /dev/tty only | auto: guard + smoke `--on-host` "every file … is 0600"; validate.sh "password not in stderr" | PASS locally |
| P22 | The bot answers DMs only, can be paused at once | kill file; `RestartPreventExitStatus=3 4`; IPAddressAllow=localhost | `efmesh-bot-pause` then DM the bot: no reply (bench, the owner's OK for TX) | unit written; **bench** |

## P6 in detail (option c, decided by owner 12-22)

Sonoran (unmodified) used to ingest the raw public topics: raw node ids, names, telemetry, neighbour info, a day
of positions, and the encrypted text bytes. the owner chose option (c) on 12-22: a sanitized stream.

**What Sonoran receives** (efmesh-ingest `sanitize.py`, 54 unit tests, one class per rule):
- only POSITION (latitude/longitude/precision, capped and re-truncated at 19 bits, ~90 x 65 m) and NodeInfo
  (pseudonym id, both names = the pseudonym's last 4 hex digits, role). No text, ever, not even ciphertext:
  packets are re-encoded decoded and Sonoran is given no channel key. No telemetry, neighbour info or traceroute;
- node and packet ids are daily HMAC pseudonyms (own key, memory only, rotating 06:00 EF time); every public
  gateway is the single label `!00707562` ("pub"); camp gateways keep their id;
- opted-out nodes (OK to MQTT off, or a deletion request) are dropped entirely.

**Where it flows**: ingest publishes to `msh/EFS/2/e/<channel>/<gateway label>`. Broker ACL (efmesh-stack
`config/broker/acl.stack`, to adopt in efmesh-broker): only `ingest` may write `msh/EFS`, only `sonoran` may read
it, and `sonoran` may read nothing else. Sonoran's `MQTT_TOPICS` lists only `msh/EFS`.

**Retention**: Sonoran's own `RETENTION_DAYS_*=1` (its minimum, set before the first migrate), plus
`efmesh-sonoran-cleanup.timer` every 30 min (efmesh-stack `scripts/sonoran_cleanup.py`, SQL shown by
`--print-sql`): deletes every row older than 24 h in every table, every node not heard in 24 h and the
node-keyed rows of those nodes, and refreshes the hourly aggregates. **Fails closed**: it touches
`/var/lib/efmesh/state/stamps/sonoran-cleanup.ok` only when every table is classified, the SQL ran and nothing
older than 24 h is left; efmesh-ingest forwards nothing while that stamp is over 2 h old.

**Verified locally (efmesh-stack `make verify`, 12-22)**: no real node id from the synthetic data anywhere in
Sonoran's DB (id columns, topics, payloads, raw packets); no names; no text or ciphertext; nothing finer than
19 bits; no opted-out node; nothing older than 24 h after cleanup; an unclassified table stops the stamp; a
stale stamp stops the feed and a clean run resumes it; the map still shows every opted-in node.

**Left open (disclose, or accept)**: Sonoran keeps up to 24 h of coarse cells per daily pseudonym (its map
track and position table); a node that stays in one 19-bit cell can be linked across days by place; positions
forged on the public root (published keys) can reach the map under a pseudonym. The site wording for the
organiser map is drafted in efmesh-site `draft/ef27` `mqtt.md`.

## P-extra: camp password file

- [ ] The server's `passwd-camp` was generated by `init.py`/the camp-login script. The repo copy holds a test camp (camp-sherwood) and must never ship. Check: `grep -c camp-sherwood /etc/efmesh/secrets/passwd-camp` prints 0.
