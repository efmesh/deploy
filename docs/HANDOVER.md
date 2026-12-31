# EF Mesh: handover

This is the starting point for anyone taking over EF Mesh, the community Meshtastic mesh for Electric Forest.
It says which repo does what, how to rebuild the firmware for a new festival year, how a release gets the
gateway login, which outside accounts the project uses, and which privacy rules the code enforces. Every repo
has its own README with build and test steps. This file links them together.

EF Mesh is an unofficial community project. It is not affiliated with or endorsed by Electric Forest,
Insomniac, Madison House Presents or the Meshtastic project. Meshtastic® is a registered trademark of
Meshtastic LLC.

Status at the time of writing (December 2026): everything below exists as local prototypes. The 2027 server
has **not** been bought or deployed, no DNS records for it exist, and no release firmware has been built.

## 1. Architecture map

```
 attendees' nodes ──LoRa──> gateways (phones: the EF Mesh app's phone uplink or the stock app's MQTT proxy;
                                   Wi-Fi nodes; camp nodes)
                                   │ TLS MQTT, write-only login, 3 channels only
                                   v
 ┌────────────────────────────── VPS (efmesh-deploy installs efmesh-stack) ─────────────────────────────┐
 │ nftables -> mosquitto (efmesh-broker config) ──> efmesh-ingest ──> busy.json, heat.json (internal)    │
 │                                   │                   └─ sanitized feed msh/EFS ──> Sonoran (private)  │
 │ haproxy :443 (SNI) -> camp fallback / placeholder site                                                │
 └───────────────────────────────────────────────────────────────────────────────────────────────────────┘
 efmesh.com (GitHub Pages, efmesh/site): guide + /setup (efmesh-setup) + /flash (efmesh-flasher) + /talk (efmesh-pages)
 phones (efmesh-app-android, efmesh-app-ios): squad chat, offline map, stage busy estimate worked out on the phone
 on-site bot host (ON HOLD for 2027): efmesh-setup bot/run.js would answer "busy" DMs from ingest's status endpoint
```

| Repo | What it is | License |
|---|---|---|
| `efmesh-site` (public today as `efmesh/site`) | The efmesh.com guide (MkDocs, GitHub Pages). Branch `draft/ef27` adds `scripts/build-all.sh`, which assembles `/setup`, `/flash` and `/talk` into one `dist/` | MIT (`LICENSE`) |
| `efmesh-app` | Shared parts of the EF Mesh phone app: product spec, EF rule vectors generated from efmesh-setup, protocol notes, the offline venue map package and `map/stages.geojson`, the on-phone stage busy rule (`spec/BUSY.md`), simulated radios (`sim/`, `sim/ef/`) | GPL-3.0-or-later |
| `efmesh-app-android` | The Android app (Kotlin, Compose): BLE, one-tap EF setup, squads, chat, map, busy estimate, and the **phone uplink** (`core/.../mqtt/PhoneUplink.kt`): the phone publishes the radio's MQTT handover for the three public channels only, with the shared `efgw` login, on by default with an off switch | GPL-3.0-or-later |
| `efmesh-app-ios` | The iPhone app (`EFMeshKit` Swift package + SwiftUI), same screens and rules; phone uplink in `EFMeshKit/Sources/EFMeshKit/Uplink/PhoneUplink.swift` | GPL-3.0-or-later |
| `efmesh-firmware` | Fork of meshtastic/firmware, branch `ef27`. EF build profile, position-precision changes, MQTT TLS verification. See `efmesh/BUILD.md` | GPL-3.0 (upstream) |
| `efmesh-flasher` | Fork of meshtastic/web-flasher, branch `ef27`. Browser flasher for the 17 EF devices, every file sha256-checked; served at `/flash/` | GPL-3.0 (upstream) |
| `efmesh-setup` | The EF rules (`src/checker.js`, `profile.js`, `squad.js`: the single source of truth the apps port), the `/setup` "Start here" page (USB wizard, phone path, squad key and invite QR, checker, printable card) and the DM busy bot (on hold) | GPL-3.0 |
| `efmesh-pages` | `site/public/talk.html` ("Why can't I talk?", public) and `site/organiser/` (stage heat, crowd flow; organisers only, behind Cloudflare Access) | GPL-3.0 |
| `efmesh-broker` | mosquitto, haproxy and nftables config: who may write which topic, per-IP limits, the camp ports. Tests for the ACL, limits and SNI fallback | GPL-3.0 |
| `efmesh-ingest` | Python MQTT ingest: channel allowlist, decryption, position coarsening, pseudonyms, stage busy index, organiser heat export, retention and wipe, the bot's status endpoint, the sanitized feed for Sonoran | GPL-3.0-or-later |
| `efmesh-stack` | The whole server as one Docker Compose model: broker, 443 router, placeholder site, ingest, organiser pages and Sonoran. Local run, seed and verify, and `make chain`: simulated EF firmware nodes set up by efmesh-setup, a squad, phone uplinks and a camp gateway through broker, ingest and Sonoran, end to end (`chain/README.md`) | GPL-3.0 |
| `efmesh-deploy` | Production kit for one Ubuntu 24.04 VPS: cloud-init, systemd units, `efmesh-guard`, wipe and backup timers, runbook, DNS and secrets plans. This file lives here | GPL-3.0 |
| `efmesh-sim` | Synthetic festival simulation (fake stages and crowd) that runs the real ingest code. `REPORT.md` has the results behind the firmware and broker settings | GPL-3.0 |

Already in the `efmesh` GitHub org and not covered here: `site`, `meshmonitor-pi-deployer`,
`efmesh-ambassador-fw`. `.github` holds the organisation defaults: `CONTRIBUTING.md`, `SECURITY.md`, the code
of conduct, issue and pull request templates, and `RUN-YOUR-OWN.md` (copying EF Mesh for another festival).
Every repo has an `AGENTS.md` (forks: `efmesh/AGENTS.md`) with its exact build and test commands.

**Sonoran** (the mesh map and dashboard at s.efmesh.com) is the Sonoran maintainers' project,
`github.com/ArizonaMeshtasticCommunity/sonoran` (GPL-3.0). EF Mesh runs it **unmodified** from its own repo and
does not vendor it: `efmesh-stack/scripts/fetch-sonoran.sh` exports the release pinned in
`efmesh-stack/vendor/sonoran.REF` into `vendor/sonoran/`, which is git-ignored. EF Mesh changes only its
configuration (`efmesh-stack/config/sonoran/`). Sonoran changes go to its maintainers as issues or pull
requests on their repo.

Local layout assumed by the scripts: all repos checked out side by side (for example `~/code/efmesh-*`), the
forks on branch `ef27`, the site on `draft/ef27`. The ingest virtualenv (`efmesh-ingest/.venv`) is shared by
stack, sim and pages. The headless-browser checks load Playwright from `PLAYWRIGHT_PATH` (or `PLAYWRIGHT` in
efmesh-pages, `PLAYWRIGHT_LIB` in efmesh-stack): point it at any installed `playwright` package.

## 2. Yearly firmware rebuild

Full detail: `efmesh-firmware/efmesh/BUILD.md`. In short:

1. In `efmesh-firmware`, merge the Meshtastic release you want into branch `ef27` and fix conflicts in the EF
   changes listed in BUILD.md ("What the EF build adds").
2. Update `efmesh/userPrefs.ef27.jsonc` for the year (channels, MQTT host and root, smart position). Keep
   `USERPREFS_MQTT_PASSWORD` as the placeholder `'SET_AT_BUILD_TIME'`.
3. Test build: `efmesh/install-prefs.sh --test`, then `efmesh/build-all.sh` (all EF envs, one at a time, load
   and disk gated), then `python3 -I efmesh/verify-dist.py efmesh/dist/<version>-ef27-<sha>`.
4. Run the native unit tests named in BUILD.md (`pio test -e native-macos ...`).
5. Check the device list against what the site recommends. If an upstream env breaks, record it in BUILD.md
   and leave it out of the flasher manifest.
6. Bench the items listed under "Bench before May" on real hardware.
7. Release build (section 3), then publish the exact source commit to the public `efmesh/firmware` repo with a
   tag, next to the binaries and `SHA256SUMS` (GPL corresponding source).
8. In `efmesh-flasher`: `EF_DIST=<dist> npm run ef27:fixtures`, then `npm run ef27:test`, `ef27:build`,
   `ef27:e2e`. The manifest's `source` field must point at the exact firmware commit (a test enforces it).
9. In `efmesh-site`: `FIRMWARE_DIR=<dist> SETUP_MQTT_PWFILE=<file> make site`, then
   `VERIFY_RELEASE=1 make verify`.

## 3. How releases get the gateway login (build time only)

Gateways publish with one shared, **write-only** login, `efgw`. It can only write the three allowed topics
(`efmesh-broker/config/acl`), and it is public by design: it ships inside every EF binary, the setup page and
the QR card, so anyone with a binary can read it out. It is still never committed to git:

- Committed sources hold only placeholders: `'SET_AT_BUILD_TIME'` in the firmware profile,
  `EF-TEST-NOT-REAL` in efmesh-setup, `REPLACE_WITH_EF_MQTT_PASSWORD` in the site's
  `ef27.yaml`. The firmware's test builds use the known test value `local-test-only`, and
  `verify-dist.py --release` fails any image that still carries it.
- **At most 31 bytes.** A radio keeps the MQTT password in a 32-byte buffer (`*MQTTConfig.password
  max_size:32` in the pinned protobufs, NUL included; username and address 63, root 31). One byte over and the
  radio rejects the whole MQTT write (Routing error, "string overflow"), so it never becomes a gateway. The
  old 38-byte setup placeholder did exactly that. `efmesh-logins` makes 24-byte passwords; efmesh-stack's
  init.py makes a 32-byte efgw one, so `efmesh-secrets-init` replaces it on first install
  (`efmesh-logins fit-public`); efmesh-setup's release build refuses anything over 31 bytes;
  `test/validate.sh static` checks all of it.
- Firmware: `efmesh/install-prefs.sh --release <file>` reads the password from a mode-600 file outside the repo
  and writes the uncommitted `userPrefs.jsonc`. It never passes through argv or a log.
- Setup page: `node scripts/build.mjs --release <file>` (or `SETUP_MQTT_PWFILE=<file>` in the site build)
  injects it with an esbuild define. The file must be outside the repo and mode 600 or 400.
- Server: `efmesh-logins rotate-public` on the VPS makes a new password, shows it once on the terminal (store it
  in the password manager) and updates the broker's password file. Rotating it means rebuilding and
  republishing the firmware, the setup page and the QR card (`docs/RUNBOOK.md`).
- The broker hashes committed in `efmesh-broker/config/` are **test** hashes only. `efmesh-guard` refuses to
  start production with test logins.
- Where each production credential lives on the server: `efmesh-deploy/docs/SECRETS.md`. Credentials a human
  needs again are kept in the project's password manager (1Password vault "EF Mesh"), never in a repo.

## 4. Outside accounts a successor needs

Names only. Ask the current owner for access; no credentials are in these repos.

- **Domain registrar** for `efmesh.com`: Cloudflare Registrar (the same Cloudflare account as DNS and Access).
- **Cloudflare**: DNS for `efmesh.com` (assumed; `docs/DNS.md` says to confirm first), and Zero Trust: a
  Tunnel plus Access applications for `s.efmesh.com` (Sonoran) and `org.efmesh.com` (organiser pages). Neither
  Access application exists yet. Plans: `docs/DNS.md`, `docs/ORGANISER.md`.
- **OVHcloud US**: the planned VPS, one VPS-3 (6 vCores, 12 GB) all year, owner's decision 2026-12-23.
  **Not bought.** Its included weekly backup must be off. Steps and sizing: `docs/PROVIDERS.md`, `docs/COST.md`.
- **Vultr**: the documented alternative (Chicago, Reserved IPv4, two sizes). Not used.
- **GitHub**: the `efmesh` organization (site on GitHub Pages, public source repos).
- **1Password**: vault "EF Mesh", the store for every credential a human needs again (`docs/SECRETS.md`).
- **Uptime Kuma push URL** (optional): alert target for `sbin/efmesh-alert`.

## 5. Privacy rules the code enforces

| Rule | Where it is enforced |
|---|---|
| Only three channels reach the server: MediumFast, forest-chat, Weather. No squad channels and no PKI DMs | Firmware profile: squad slot uplink off (`efmesh/userPrefs.ef27.jsonc`). Setup page: uplink on the three public channels only (`src/profile.js`). Apps' phone uplink: those three channels matched by name and key, never a squad or DM (`PhoneUplink.kt` `isEfPublic`, `PhoneUplink.swift` `efPublic`). Broker: `efgw` may write only those three topics (`efmesh-broker/config/acl`). Ingest: channel allowlist, everything else dropped (`efmesh_ingest/config.py`, `ingest.py`) |
| Positions are stored no finer than 19 bits per axis (about 90 x 65 m at EF) | `efmesh_ingest/position.py`; firmware never puts more than 19 bits on forest-chat (`src/mesh/PositionPrecision.cpp`) |
| No real node ids: daily pseudonyms from in-memory keys that are never written to disk | `efmesh-ingest` README "Node pseudonyms"; `efmesh-guard` refuses to start if a key file exists |
| k ≥ 5: no count under 5 is stored or shown. The busy index applies it to the noisy count | `efmesh_ingest/heat.py`, `busy.py`; `schema.sql` CHECK (n >= 5) |
| Busy levels and crowd views from the server are internal only: organiser pages behind Access (and the mesh bot, on hold), never the public site. The apps' stage busy estimate is worked out on each phone from what its radio hears and is never sent | `efmesh-pages/test/public-guard.mjs`, run by the site build; ingest status endpoint is loopback plus token |
| 30-day retention, purged hourly inside ingest | `Config.retention_days = 30`, `Ingestor` purge; README "Retention, deletion and the festival-end wipe" |
| Festival-end wipe: every table deleted at festival end + 30 days; the server then removes all data volumes | ingest `--festival-end`; `efmesh-deploy` `sbin/efmesh-wipe` and `efmesh-wipe.timer`; `efmesh-guard` refuses to collect without a valid end date or after the wipe date |
| Deletion requests remove a node and keep it out until the wipe | `python -m efmesh_ingest.purge --node ...` |
| Sonoran sees only the sanitized feed and keeps 24 h | broker ACL (`sonoran` reads only `msh/EFS`), `efmesh_ingest/sanitize.py`, `efmesh-stack/scripts/sonoran_cleanup.py` |
| Backups hold config files only, encrypted, never node data | `efmesh-deploy/sbin/efmesh-backup` |

Before go-live, every promise is mapped to a check in `docs/PREFLIGHT.md`.

## 6. One server all year

The plan (owner's decision, 2026-12-23) is **one OVHcloud US VPS-3** (6 vCores, 12 GB, 100 GB NVMe, about
$148 a year with DDoS and the IPv4 included), running all year so people can test their nodes any time, and
carrying the festival on the same box. No box moves and no Reserved IP.
- `EFMESH_SIZE=yearround` in `/etc/efmesh/stack.env` picks `efmesh-deploy/config/size/yearround.env`: memory
  caps, Postgres settings, Sonoran workers and job ceilings, ingest batch size. Nothing else. Privacy and
  security settings are the same in every size, and `test/validate.sh` fails if they ever differ.
- Its cloud-init file is `cloud-init/user-data.yearround.yaml` (rendered by `cloud-init/render.py`). If OVH's
  order form takes no user-data, `sbin/efmesh-provision-ssh` applies it over SSH through cloud-init's NoCloud
  seed (dry run unless `--execute`; `docs/RUNBOOK.md` section 1).
- **The included weekly OVH backup must be off** (no copies of raw node data). If it can't be turned off, that
  is a blocker for the owner (`docs/PROVIDERS.md` step 2).
- The festival-end wipe still ends each season. Afterwards the box stays up with no data, and the stack starts
  again only once the next festival's last day is set (`docs/RUNBOOK.md` section 11, "One year-round box
  after the wipe").
- The Vultr alternative is still in the kit: `offseason` (4 GB), `offseason-2gb` and `festival` (8 GB)
  profiles, and box moves between them with `sbin/efmesh-migrate` (`docs/RUNBOOK.md` section 13).

## 7. Where to start

1. Read this file, then `README.md` in efmesh-stack and efmesh-deploy.
2. Run the tests in each repo (each `AGENTS.md` and README has the command), then `make up seed verify` and
   `make chain` in efmesh-stack.
3. Deploying: `docs/RUNBOOK.md`, after `docs/PREFLIGHT.md`.
