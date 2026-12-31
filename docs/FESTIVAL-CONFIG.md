# Spec: one festival config file (not built)

**Status: spec only. No code reads this file yet.** Today the festival's identity is spread over about a
dozen repos (efmesh/.github `RUN-YOUR-OWN.md` section 3 walks through them by hand). This spec lists every
per-festival value, where each one lives today, and the shape of a single file that could replace the hand
edits. It is written so a contributor, or an AI agent, can build it in small steps.

## Goal

- One file, `festival.yaml`, holds every value that changes from one festival (or one year) to the next.
- A generator writes the values into the places that read them today, so the existing tests keep working
  unchanged. A `--check` mode fails when any repo disagrees with the file (the same pattern as efmesh-app
  `spec/gen-vectors.mjs --check`).
- No secrets in the file, ever. Logins and passwords stay where docs/SECRETS.md puts them; the file only
  names them.
- Privacy floors are not festival settings. The file may make them stricter, never looser (see
  "Not configurable" below).

## Where it would live

In efmesh-setup, next to the rules it describes (`festival.yaml` at the repo root), because efmesh-setup is
already the single source of truth that the apps port. The generator (`scripts/festival-apply.mjs`) runs from
there over the sibling checkouts, like `gen-vectors.mjs` does.

## Every per-festival value and where it lives today

Paths are relative to each repo. "Ports" means a hand-kept copy of the efmesh-setup value, checked by the
shared vectors.

### Event and dates

| Key | EF 2027 value | Lives today |
|---|---|---|
| `event.name`, `event.short` | Electric Forest, EF | site `mkdocs.yml`, `docs/index.md`, `docs/docs/2027/*.md`; setup `web/`; pages `site/public/talk.html`, `assets/talk.js`; apps' word files (Android `PlainWords.kt`, iOS `AppWords.swift`); store text in app `docs/STORE-LISTING.md` |
| `event.year`, `event.tag` | 2027, `ef27` | firmware branch and `efmesh/userPrefs.ef27.jsonc`; flasher branch and `utils/ef27/`, `npm run ef27:*`; site `docs/docs/2027/`, `draft/ef27`; setup `isEfBuild` (`.ef<yy>`), ported in Android `Checker.kt`, iOS `Checker.swift` |
| `event.lastDay` | 2027-06-27 | deploy `/etc/efmesh/festival.env` `FESTIVAL_END` (from `config/festival.env.example`); ingest `--festival-end` (via deploy `compose/compose.prod.yaml`); deploy `docs/RUNBOOK.md` header and sections 10-11, `docs/FESTIVAL-DAY.md`; site privacy wording `docs/docs/2027/mqtt.md` |
| `event.wipeAfterDays` | 30 (floor, see below) | ingest `efmesh_ingest/config.py` `wipe_after_days`; deploy `sbin/efmesh-wipe`, `sbin/efmesh-guard`, `lib/common.sh`; site `mqtt.md` |
| `event.timezone`, `event.dayStartsAt` | America/Detroit, 06:00 (daily pseudonym rotation) | ingest `config.py` `rotation_tz`, `rotation_hour`; deploy `docs/PREFLIGHT.md` P6 |
| `event.firmwareFreeze` | firmware 2.8.4, frozen May 15 | setup `src/checker.js` `EF.buildVersion` (ported: Android `Checker.kt` `BUILD_VERSION`, iOS `Checker.swift` `buildVersion`) |
| `event.firmwareFloor` | 2.7.0 | setup `EF.floor` (ported the same way) |

### Radio (LoRa and channels)

| Key | EF 2027 value | Lives today |
|---|---|---|
| `radio.region` | US | setup `src/checker.js` `EF.region`, `src/profile.js`; firmware `userPrefs.ef27.jsonc` `USERPREFS_CONFIG_LORA_REGION`; ported in both apps' `Profile` and `Checker`; site settings page |
| `radio.preset` | MediumFast | setup `EF.preset`; firmware `USERPREFS_LORACONFIG_MODEM_PRESET`; apps (ported); pages `talk.js`; site |
| `radio.hopLimit` | 3 (event mode) | setup `src/profile.js`; firmware `USERPREFS_EVENT_MODE_HOP_LIMIT`; pages `talk.js` |
| `channels.primary` | blank name, default key | setup `EF.publicNames`, `src/profile.js`; firmware `USERPREFS_CHANNEL_0_*` |
| `channels.public[]` (name, key, precision) | `forest-chat` (published key, 19 bits), `Weather` | setup `src/squad.js` `FOREST_CHAT_KEY_B64`, `FOREST_CHAT_PRECISION`, `src/checker.js` `EF.forestChatKeyB64`, `EF.publicNames`; firmware `USERPREFS_CHANNEL_2_*`, `USERPREFS_EF_FOREST_MAX_PRECISION`; ingest `config.py` `DEFAULT_CHANNELS`; broker `config/acl` (topic names); Sonoran `stack/config/sonoran/sonoran.env.in` `MQTT_TOPICS`; Android `core/.../rules/Squad.kt`, `Checker.kt`, `Profile.kt`, `mqtt/PhoneUplink.kt` `EF_PUBLIC`; iOS `EF/Squad.swift`, `Checker.swift`, `Profile.swift`, `Uplink/PhoneUplink.swift` `efPublic` |
| `channels.sampleSquad` (name, key) | `chgme-squad`, key printed on the public QR | setup `src/squad.js` `PLACEHOLDER_NAME`, `PLACEHOLDER_KEY_B64`; firmware `USERPREFS_CHANNEL_1_*`; apps (ported) |
| `position.smart` (min distance, min interval), broadcast and telemetry intervals | 200 m / 300 s; 900 s; 1800 s | firmware `USERPREFS_EF_SMART_*`, `USERPREFS_CONFIG_POSITION_BROADCAST_INTERVAL`, `USERPREFS_CONFIG_DEVICE_TELEM_UPDATE_INTERVAL`, `USERPREFS_EF_SECONDARY_*`; setup `src/profile.js`; the evidence is efmesh-sim `REPORT.md` |
| `devices[]` | 17 recommended boards | flasher `utils/ef27/allowlist.ts`; firmware `efmesh/build-all.sh` env list; site `docs/docs/recommended-hardware.md` |

### Server and names

| Key | EF 2027 value | Lives today |
|---|---|---|
| `domain` | efmesh.com | site `CNAME`; deploy `docs/DNS.md`; every host below |
| `mqtt.host` | mqtt.efmesh.com | setup `src/mqtt.js` `EF_MQTT`; firmware `USERPREFS_MQTT_ADDRESS`; Android `core/.../rules/EfMqtt.kt`; iOS `EF/Profile.swift`; broker `config/haproxy.cfg`; deploy `sbin/efmesh-cert`, `sbin/efmesh-migrate`, `systemd/vps/certbot-renew-override.conf`, `docs/RUNBOOK.md` |
| `mqtt.campHost` | camp-mqtt.efmesh.com | deploy `config/stack.env.example` `CAMP_SNI`; broker `config/haproxy.cfg`; deploy `sbin/efmesh-cert` |
| `mqtt.root`, `mqtt.campRoot`, `mqtt.sanitizedRoot` | `msh/EF`, `msh/EFT`, `msh/EFS` | setup `src/profile.js` `EF_MQTT_ROOT`; firmware `USERPREFS_MQTT_ROOT_TOPIC`; ingest `config.py` `mqtt_root`, `trusted_root`, `--sanitize-root`; broker `config/acl`; stack `config/sonoran/sonoran.env.in`; Android `EfMqtt.kt`; iOS `Profile.swift` |
| `mqtt.gatewayUser` | `efgw` (the password is a secret, injected at build time) | firmware `USERPREFS_MQTT_USERNAME`; setup `src/mqtt.js`; broker `config/acl`; deploy `sbin/efmesh-logins` |
| `hosts.sonoran`, `hosts.organiser` | s.efmesh.com, org.efmesh.com (both behind Access) | deploy `docs/DNS.md`, `docs/ORGANISER.md`; stack `config/sonoran/` |
| `server.size` | yearround (OVH VPS-3) | deploy `/etc/efmesh/size` from cloud-init, `config/size/*.env`, `docs/COST.md` |
| `server.sonoranRef` | the pinned release | stack `vendor/sonoran.REF` |
| `contact.privacy` | the project's privacy role address | site `docs/docs/2027/app.md`, `mqtt.md` |

### Map, stages and the busy estimate

| Key | EF 2027 value | Lives today |
|---|---|---|
| `map.year`, `map.carryStagesFrom` | 2027, borrowing 2026 stages until the venue map is out | app `map/years/<year>/`, `busy-hints.json` `carryStagesFrom`; `map/tools/build_all.sh` writes `map/package/` and `map/stages.geojson` |
| `stages` (outlines) | generated, never hand-edited | app `map/stages.geojson` -> ingest `--stages`, deploy `STAGES_GEOJSON` (`/etc/efmesh/stages/stages.geojson`) |
| `busy.thresholds` per stage | placeholders | app `map/years/<year>/busy-hints.json` -> `map/package/years/<year>/busy.json`; rule in `spec/BUSY.md` |
| `busy.heardWithinMin` | 35 | app `busy-hints.json` (derived from the firmware's slowest regular packet, 30 min, + 5); ingest `config.py` `presence_window_s` (used by `efmesh_ingest/busy.py`) |
| `sim.venue` | fake layout | sim `efsim/geo.py` |

### App identity

| Key | EF 2027 value | Lives today |
|---|---|---|
| `app.id` | `com.efmesh.app` (placeholder) | Android `app/build.gradle.kts` `applicationId`; iOS `project.yml` `bundleIdPrefix`, `EFM_BUNDLE_ID` |
| `app.name`, icon, store text | EF Mesh | app `brand/`, `docs/STORE-LISTING.md`; apps' word files |
| `app.sourceUrl` | empty until the repos are public | Android `screens/Tabs.kt` `SOURCE_URL`; iOS `App/Screens/Help.swift` `EFLinks.source`, `sourcePublished` |

### Bot (on hold for 2027)

| Key | Value | Lives today |
|---|---|---|
| `bot.enabled`, `bot.nodeName` | off; name not chosen | setup `bot/config.sample.json`, `bot/busybot.js` (reply text names efmesh.com paths); deploy `systemd/bothost/`, `sbin/efmesh-bot-pause` |

## Not configurable (privacy floors)

These come from the privacy promises (deploy `docs/PREFLIGHT.md`, efmesh/.github `CONTRIBUTING.md` section 5).
The file may only make them stricter, and the generator refuses a looser value:

- public positions at most 19 bits (`radio`/`channels` precision, ingest `max_precision_bits`);
- squad channels and private DMs never uplinked (ACL, ingest allowlist, apps' uplink filter);
- organiser counts k >= 5; no message text stored; packets kept at most 6 h;
- raw data deleted at most 30 days after `event.lastDay`; Sonoran retention at most 24 h.

## Sketch of the file

```yaml
# festival.yaml: every per-festival value. No secrets.
event:   { name: Electric Forest, short: EF, year: 2027, tag: ef27, lastDay: 2027-06-27,
           wipeAfterDays: 30, timezone: America/Detroit, dayStartsAt: "06:00",
           firmwareFreeze: 2.8.4, firmwareFloor: 2.7.0 }
radio:   { region: US, preset: MediumFast, hopLimit: 3 }
channels:
  primary: { name: "", key: default }
  public:  [ { name: forest-chat, keyB64: "...", precision: 19 }, { name: Weather, keyB64: "Ww==" } ]
  sampleSquad: { name: chgme-squad, keyB64: "..." }
position: { smartMinDistanceM: 200, smartMinIntervalS: 300, broadcastS: 900, telemetryS: 1800 }
mqtt:    { host: mqtt.efmesh.com, campHost: camp-mqtt.efmesh.com, root: msh/EF, campRoot: msh/EFT,
           sanitizedRoot: msh/EFS, gatewayUser: efgw }
hosts:   { sonoran: s.efmesh.com, organiser: org.efmesh.com }
map:     { year: 2027, carryStagesFrom: 2026 }
app:     { id: com.efmesh.app, name: EF Mesh, sourceUrl: "" }
bot:     { enabled: false }
```

## Build order (suggested pull requests)

1. Add `festival.yaml` and a reader in efmesh-setup; make `src/checker.js`, `profile.js`, `squad.js`, `mqtt.js`
   read it at build time. Vectors must come out byte-identical.
2. `festival-apply.mjs --check` over the siblings: report every place above that disagrees, change nothing.
3. Writers, one repo per pull request: firmware `userPrefs`, ingest defaults, broker ACL and haproxy, deploy
   `festival.env` and `stack.env` examples, Sonoran env, apps' ported constants (then the vectors), site and
   pages words last (they are prose; the checker can flag stale years and hosts, a person rewrites).
4. Add the `--check` run to each repo's test command, so a drift fails before release.
