# efmesh-deploy: EF Mesh 2027 production deploy kit (local only, never run)

Everything needed to put the EF Mesh server on **one rented Ubuntu 24.04 VPS** once the owner approves a
server, plus how to run it, prove it, and take it down after the festival. **Nothing here has been
deployed**: no account, purchase, DNS record, SSH session or push was made to write it.

Primary path: **one OVHcloud US VPS-3 (6 vCores, 12 GB) running all year**, size profile `yearround` (decided
2026-12-23). Vultr (Chicago) is the documented alternative; Hetzner and DigitalOcean are notes. Production never
runs on the owner's Mac or other home hardware.

| Read | For |
|---|---|
| [docs/HANDOVER.md](docs/HANDOVER.md) | **start here if you are new**: which repo does what, yearly firmware rebuild, outside accounts, privacy rules |
| [docs/RUNBOOK.md](docs/RUNBOOK.md) | deploy, verify, camps, rotate, ban, pause bot, deletion request, emergency wipe, teardown |
| [docs/PREFLIGHT.md](docs/PREFLIGHT.md) | every privacy promise mapped to a check, run before go-live |
| [docs/FESTIVAL-DAY.md](docs/FESTIVAL-DAY.md) | festival-week checklist: arrival, gateways up, daily checks, monitoring, the end-of-festival wipe |
| [docs/FESTIVAL-CONFIG.md](docs/FESTIVAL-CONFIG.md) | spec (not built): one festival config file; every per-festival value and where it lives today |
| [docs/SECRETS.md](docs/SECRETS.md) | where every credential lives, its mode and owner; what is memory-only |
| [docs/DNS.md](docs/DNS.md) | the records to create (listed, not created), and the auth recommendation for s.efmesh.com |
| [docs/ORGANISER.md](docs/ORGANISER.md) | organiser pages (stage heat, crowd flow) on org.efmesh.com behind Access: plan, serving (efmesh-stack `organiser`, profile off), checks (nothing created) |
| [docs/PROVIDERS.md](docs/PROVIDERS.md) | OVHcloud US VPS-3 step by step (backup off, Edge Network Firewall, IPv6); Vultr alternative; Hetzner and DigitalOcean notes |
| [docs/COST.md](docs/COST.md) | the OVH year-round plan (about $148 a year) and its caps; below it, the superseded Vultr analysis (box size, dated prices, "Two sizes") |
| [docs/RUNBOOK.md](docs/RUNBOOK.md) section 1 | deploy, including `sbin/efmesh-provision-ssh` when the provider takes no user-data |
| [docs/RUNBOOK.md](docs/RUNBOOK.md) section 11 | the year-round box after the festival-end wipe |
| [docs/RUNBOOK.md](docs/RUNBOOK.md) section 13 | Vultr alternative: change box size (off-season 4 GB <-> festival 8 GB), `sbin/efmesh-migrate`, Reserved IP, TLS order |
| [docs/STACK-CONTRACT.md](docs/STACK-CONTRACT.md) | what this kit expects from ~/code/efmesh-stack (and what it must change) |

## Layout

```
cloud-init/user-data*.yaml    base OS layer, one per size: .yearround (primary), user-data.yaml (festival), .offseason, .offseason-2gb
                              (rendered by cloud-init/render.py from host/ + head/tail)
bootstrap/bootstrap.sh        installs this kit on the box (idempotent; never starts the stack)
bootstrap/vendor.sh           refresh vendor/ from ~/code/efmesh-broker (operator machine)
host/                         sshd, nftables base table, journald, logrotate, docker, apt, sysctl
vendor/                       efmesh-broker's nftables ruleset (pinned commit + sha256), ISRG Root X1
config/*.example              /etc/efmesh/{festival.env,stack.env,backup.recipient,acme.email}
config/size/*.env             size profiles (yearround; Vultr: offseason, offseason-2gb, festival): sizing only, picked by EFMESH_SIZE
compose/compose.prod.yaml     production override on top of efmesh-stack's compose.yml
systemd/vps/                  stack, wipe (+timer), backup (+timer), sonoran-cleanup (+timer), alert@, certbot drop-in
systemd/bothost/              busy bot + its SSH tunnel + udev rule (on-site machine, NOT the VPS)
sbin/                         efmesh-guard, -wipe, -backup, -logins (camp cards), -ban, -cert,
                              -secrets-init, -compose, -fw-reload, -alert, -bot-pause (bot host),
                              -migrate (operator machine: move to a box of another size, dry run by default),
                              -provision-ssh (operator machine: apply user-data over SSH as a NoCloud seed, dry run by default)
test/smoke.sh                 post-deploy smoke test (mosquitto_pub/sub, openssl, curl)
test/validate.sh              local validation (shellcheck, nft -c, cloud-init schema, compose config per size, mosquitto)
test/sizes.py                 size-profile checks used by validate.sh (caps vs budget, sizes differ only in sizing)
```

## How the pieces fit

```
gateways --TLS 8883 (efgw, public)------------\
camps ----TLS 8884 (camp-*), or 443 SNI-------> nft (base deny + per-IP limits) -> broker (mosquitto)
                                                                                    |      \
                                                  efmesh-ingest (host net, loopback status :8787)   Sonoran
                                                      |  in-process hourly purge, festival-end wipe   |
bot host (on site, node on USB) --ssh -L 8787-> VPS loopback       cloudflared -> s.efmesh.com (Access: owner)
```

Data lifecycle, all fail-closed:
- **Hourly purge** is inside efmesh-ingest (review M5), so there is no purge timer.
- **The festival-end wipe** has two layers. Ingest wipes its own tables at festival end + 30 days. `efmesh-wipe.timer` (hourly)
  then stops the stack and removes every data volume, verifies, and marks `WIPED`. If anything fails, it marks
  `WIPE-FAILED` and the stack stays down.
- **`efmesh-guard`** runs before every start. It refuses to collect without a valid festival end date, after the wipe
  date, with loose secret modes, with test logins, without an ACME cert, or without the wipe timer.
- **Backups** are an allowlist of config files only, age-encrypted, and never raw node data.

## Validate (local only)

```
test/validate.sh static    # no Docker
test/validate.sh           # + nft -c, guard/wipe logic, mosquitto hash/ACL, compose config, cloud-init schema
```
Docker steps wait for 1-min load < 12, use only `efmesh-deploy-val-*` containers with no published ports,
and remove them. The last run is recorded in the commit message.

## License

GPL-3.0-or-later (see `LICENSE`), like the other EF Mesh repos. Copyright (C) 2026 EF Mesh contributors.
