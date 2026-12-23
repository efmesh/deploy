#!/usr/bin/env bash
# EF Mesh VPS bootstrap: installs this kit onto a box that ran cloud-init/user-data.yaml.
# Idempotent: re-run after any change to this repo. Run as root from /opt/efmesh/deploy.
#
#   sudo /opt/efmesh/deploy/bootstrap/bootstrap.sh            # install/refresh everything, start nothing
#   sudo /opt/efmesh/deploy/bootstrap/bootstrap.sh --check    # only report what is missing
#
# Expects (RUNBOOK "Deploy"): /opt/efmesh/{deploy,stack,broker,ingest} cloned from git bundles made on
# the operator's machine. It never starts the stack: that is a separate, deliberate step after the
# pre-flight checklist (docs/PREFLIGHT.md).
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
OPT=/opt/efmesh
CHECK=0
[ "${1:-}" = --check ] && CHECK=1

say()  { printf '== %s\n' "$*"; }
miss=0
need() { if [ ! -e "$1" ]; then echo "MISSING: $1 ($2)"; miss=1; fi; }

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
# shellcheck disable=SC1091
. /etc/os-release
[ "$ID" = ubuntu ] && [ "$VERSION_ID" = 24.04 ] || { echo "Ubuntu 24.04 only (this is $PRETTY_NAME)" >&2; exit 1; }
[ "$(dpkg --print-architecture)" = amd64 ] || echo "warning: not amd64 (Sonoran's images are tested on amd64)"

say "preconditions"
cloud-init status --wait >/dev/null 2>&1 || true
need /etc/efmesh/CLOUD-INIT-DONE "cloud-init/user-data.yaml did not finish"
for r in stack broker ingest; do need "$OPT/$r/.git" "git clone of the efmesh-$r bundle (RUNBOOK Deploy step 2)"; done
need "$OPT/stack/compose.yml" "efmesh-stack checkout"
for c in docker nft certbot age python3 mosquitto_pub; do command -v "$c" >/dev/null || { echo "MISSING command: $c"; miss=1; }; done
docker compose version >/dev/null 2>&1 || { echo "MISSING: docker compose v2"; miss=1; }
if [ "$CHECK" = 1 ]; then exit "$miss"; fi
[ "$miss" = 0 ] || { echo "fix the above, then re-run" >&2; exit 1; }

say "vendored ruleset matches VENDORED.txt"
want=$(sed -n '/^nftables-efmesh.nft/,/^$/s/^  sha256: //p' "$HERE/vendor/VENDORED.txt")
have=$(sha256sum "$HERE/vendor/nftables-efmesh.nft" | cut -d' ' -f1)
[ "$want" = "$have" ] || { echo "vendor/nftables-efmesh.nft sha256 $have != VENDORED.txt $want" >&2; exit 1; }
# The broker checkout on this box must carry the same ruleset (the stack reads haproxy.cfg from it).
if ! cmp -s "$HERE/vendor/nftables-efmesh.nft" "$OPT/broker/deploy/nftables-efmesh.nft"; then
  echo "warning: $OPT/broker has a different nftables-efmesh.nft than vendor/: refresh with bootstrap/vendor.sh"
fi

say "host config (same files cloud-init wrote; host/ is the source)"
install -D -m 0644 "$HERE/host/ssh/01-efmesh.conf" /etc/ssh/sshd_config.d/01-efmesh.conf
install -D -m 0755 "$HERE/host/nftables/nftables.conf" /etc/nftables.conf
install -D -m 0644 "$HERE/host/nftables/00-efmesh-base.nft" /etc/nftables.d/00-efmesh-base.nft
install -D -m 0644 "$HERE/vendor/nftables-efmesh.nft" /etc/nftables.d/50-efmesh.nft
install -D -m 0644 "$HERE/host/journald/efmesh.conf" /etc/systemd/journald.conf.d/efmesh.conf
install -D -m 0644 "$HERE/host/logrotate/efmesh" /etc/logrotate.d/efmesh
install -D -m 0644 "$HERE/host/apt/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades
install -D -m 0644 "$HERE/host/apt/52efmesh-unattended-upgrades" /etc/apt/apt.conf.d/52efmesh-unattended-upgrades
install -D -m 0644 "$HERE/host/sysctl/90-efmesh.conf" /etc/sysctl.d/90-efmesh.conf
if ! cmp -s "$HERE/host/docker/daemon.json" /etc/docker/daemon.json; then
  install -D -m 0644 "$HERE/host/docker/daemon.json" /etc/docker/daemon.json
  if systemctl is-active --quiet efmesh-stack.service; then
    echo "NOTE: daemon.json changed; restart docker in a maintenance window (it restarts every container)"
  else
    systemctl restart docker.service
  fi
fi
sysctl --system >/dev/null
systemctl restart systemd-journald
sshd -t && systemctl reload ssh.service

say "firewall: check both tables, then load ONLY them (never a full nftables restart with Docker up)"
nft -c -f /etc/nftables.d/00-efmesh-base.nft
nft -c -f /etc/nftables.d/50-efmesh.nft
nft -f /etc/nftables.d/00-efmesh-base.nft
nft -f /etc/nftables.d/50-efmesh.nft
systemctl enable nftables.service >/dev/null

say "scripts and units"
install -D -m 0644 "$HERE/lib/common.sh" /usr/local/lib/efmesh/common.sh
for f in "$HERE"/sbin/efmesh-*; do
  case "${f##*/}" in efmesh-bot-pause|efmesh-migrate) continue ;; esac   # bot host / operator machine only
  install -m 0755 "$f" "/usr/local/sbin/${f##*/}"
done
for u in "$HERE"/systemd/vps/*.service "$HERE"/systemd/vps/*.timer; do
  install -m 0644 "$u" "/etc/systemd/system/${u##*/}"
done
install -D -m 0644 "$HERE/systemd/vps/certbot-renew-override.conf" /etc/systemd/system/certbot.service.d/efmesh.conf
systemctl daemon-reload

say "directories"
install -d -m 0755 /etc/efmesh /etc/efmesh/stages /var/lib/efmesh /var/lib/efmesh/state
install -d -m 0750 -g adm /var/log/efmesh
install -d -m 0700 /var/backups/efmesh
[ -e /etc/efmesh/festival.env ] || install -m 0644 "$HERE/config/festival.env.example" /etc/efmesh/festival.env
[ -e /etc/efmesh/stack.env ] || install -m 0644 "$HERE/config/stack.env.example" /etc/efmesh/stack.env
# Box size: the size's cloud-init file writes /etc/efmesh/size (EFMESH_SIZE=...). Fill an empty or missing
# EFMESH_SIZE in stack.env from it; never change a size that is already set (efmesh-migrate restore does that).
marker=$(sed -n 's/^EFMESH_SIZE=\([a-z0-9-]*\)$/\1/p' /etc/efmesh/size 2>/dev/null | head -n 1)
cur=$(sed -n 's/^EFMESH_SIZE=\([a-z0-9-]*\)[[:space:]]*$/\1/p' /etc/efmesh/stack.env | tail -n 1)
if [ -n "$marker" ] && [ -z "$cur" ]; then
  if grep -q '^EFMESH_SIZE=' /etc/efmesh/stack.env; then
    sed -i "s/^EFMESH_SIZE=.*/EFMESH_SIZE=$marker/" /etc/efmesh/stack.env
  else
    echo "EFMESH_SIZE=$marker" >> /etc/efmesh/stack.env
  fi
  cur=$marker
fi
[ -n "$marker" ] && [ -n "$cur" ] && [ "$marker" != "$cur" ] \
  && echo "warning: stack.env says EFMESH_SIZE=$cur, cloud-init said $marker (/etc/efmesh/size)"
[ -e /etc/efmesh/backup.recipient ] || install -m 0644 "$HERE/config/backup.recipient.example" /etc/efmesh/backup.recipient
[ -e /etc/efmesh/acme.email ] || install -m 0644 "$HERE/config/acme.email.example" /etc/efmesh/acme.email

say "secrets (created if missing, never printed)"
/usr/local/sbin/efmesh-secrets-init

say "timers: the wipe clock runs from now on, even before the stack starts"
systemctl enable --now efmesh-wipe.timer efmesh-backup.timer efmesh-sonoran-cleanup.timer
# The stack is NOT enabled or started here. See docs/PREFLIGHT.md, then:
#   systemctl enable --now efmesh-stack.service

say "next steps"
grep -qE '^EFMESH_SIZE=[a-z]' /etc/efmesh/stack.env || echo "- set EFMESH_SIZE in /etc/efmesh/stack.env (yearround, offseason, offseason-2gb or festival)"
grep -q '^FESTIVAL_END=20[0-9][0-9]-' /etc/efmesh/festival.env || echo "- set FESTIVAL_END in /etc/efmesh/festival.env (the owner's date)"
grep -q REPLACE /etc/efmesh/backup.recipient && echo "- put the age backup recipient in /etc/efmesh/backup.recipient"
grep -q REPLACE /etc/efmesh/acme.email && echo "- put the ACME contact address in /etc/efmesh/acme.email"
[ -e /etc/efmesh/secrets/certs/.acme ] || echo "- after DNS points here: efmesh-cert issue"
[ -s /etc/efmesh/stages/stages.geojson ] || echo "- GPS-walked stage polygons -> /etc/efmesh/stages/stages.geojson"
echo "- then docs/PREFLIGHT.md, then: systemctl enable --now efmesh-stack.service; test/smoke.sh from your machine"
