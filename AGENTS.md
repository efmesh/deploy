# AGENTS.md: efmesh-deploy (putting the EF Mesh server on one VPS)

For people and AI agents. Contributing rules for every EF Mesh repo: `CONTRIBUTING.md` in the `efmesh/.github`
repo. **New here? Read `docs/HANDOVER.md` first**: it is the map of every EF Mesh repo.

## What this repo is

The production kit for one Ubuntu 24.04 VPS: cloud-init per box size (`cloud-init/`, rendered by
`cloud-init/render.py`), systemd units and timers (`systemd/`), operator tools (`sbin/`: guard, wipe, backup,
logins, certificates, bans, migrate, SSH provisioning), example config (`config/*.example`, `config/size/`) and
the runbook. It installs `efmesh-stack` with `efmesh-broker`'s config. **Nothing here has been deployed.**

## How it fits

Everything server-side ends here: the broker config (efmesh-broker), the ingest (efmesh-ingest), Sonoran and
the organiser pages, all as efmesh-stack's Compose model, plus host hardening, secrets, DNS and the
festival-end wipe. `docs/STACK-CONTRACT.md` says what this kit expects from efmesh-stack.

## Commands (local only; nothing here touches a remote host, a cloud account or DNS)

```sh
test/validate.sh static     # verified 2026-12-30: "13 passed, 0 failed" (shellcheck, compile, render --check, YAML, phrase check)
test/validate.sh            # + Docker: nft -c, guard/wipe logic, mosquitto hash/ACL, compose config per size, cloud-init schema
python3 cloud-init/render.py --check
```

`test/validate.sh` reads the stack from `EFMESH_STACK_DIR` (default: `code/efmesh-stack` in your home folder).
The full Docker run and `test/smoke.sh` (post-deploy, against a real box) were not run for this file.
`sbin/efmesh-provision-ssh` is a dry run unless `--execute`; never run it, or anything in `sbin/`, against a
box without the owner's yes.

## Rules that must not break

- Only the owner decides purchases, providers, DNS, dates and anything that contacts people
  (`docs/RUNBOOK.md`, "Who does what"). An agent never runs deploy steps on its own.
- No credentials in git: placeholders and `*.example` only. Secrets live on the box (`docs/SECRETS.md`);
  some are memory-only. The shared gateway login is at most 31 bytes (`test/validate.sh static` checks it).
- Provider backups and snapshots stay off: they would copy raw node data.
- `efmesh-guard` refuses to start with test logins, a missing or past `FESTIVAL_END`, a pseudonym key file on
  disk, or size keys in `stack.env`. Don't weaken it; add a check instead.
- The festival-end wipe (`sbin/efmesh-wipe`, `efmesh-wipe.timer`) must keep working and verify itself.
- Size profiles differ only in sizing; privacy and security settings are identical (validate.sh fails if not).
- Busy and organiser data never at a public URL. Sonoran and organiser pages only behind Access.
- Every privacy promise keeps its check in `docs/PREFLIGHT.md`.

## Where to start reading

1. `docs/HANDOVER.md` (repo map, yearly firmware rebuild, outside accounts, privacy rules and where enforced).
2. `README.md` (layout), `docs/RUNBOOK.md` (deploy, verify, camps, rotate, ban, wipe, teardown, new season).
3. `docs/PREFLIGHT.md`, `docs/SECRETS.md`, `docs/DNS.md`, `docs/ORGANISER.md`, `docs/PROVIDERS.md`, `docs/COST.md`.
4. `sbin/efmesh-guard`, `sbin/efmesh-wipe`, `systemd/`.
