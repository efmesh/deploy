#!/usr/bin/env bash
# ok/bad always return 0, so "test && ok || bad" is a safe if-then-else here; the guard test body
# is single-quoted on purpose (it runs in the container); cleanup runs from the EXIT trap.
# shellcheck disable=SC2015,SC2016,SC2329
# Local validation of the deploy kit. Never touches a remote host, a cloud account or DNS.
# Docker steps start only throwaway containers named efmesh-deploy-val-*, with no published ports,
# wait for 1-min load < 12 before each, and remove them afterwards. Other containers and the Docker
# VM itself are never touched.
#
#   test/validate.sh            all steps
#   test/validate.sh static     no Docker: shellcheck, python compile, render --check, YAML parse, phrase check
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
STACK=${EFMESH_STACK_DIR:-$HOME/code/efmesh-stack}
# Under $HOME: the Docker VM (Colima) shares only the home directory, not the macOS temp dirs.
mkdir -p "$HOME/.cache"
SCRATCH=$(mktemp -d "$HOME/.cache/efmesh-deploy-val.XXXXXX")
NAME=efmesh-deploy-val
pass=0 fail=0
ok()  { pass=$((pass + 1)); printf 'ok    %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL  %s\n' "$*"; }
cleanup() {
  docker ps -aq --filter "name=^${NAME}-" | xargs -r docker rm -f >/dev/null 2>&1
  rm -rf "$SCRATCH"
}
trap cleanup EXIT
waitload() {
  while :; do
    l=$(sysctl -n vm.loadavg 2>/dev/null | awk '{print $2}'); l=${l:-0}
    awk -v l="$l" 'BEGIN{exit !(l < 12)}' && return 0
    echo "   (load $l >= 12, waiting 30 s)"; sleep 30
  done
}
alive() { [ "$(docker inspect -f '{{.State.Running}}' "$NAME-mosq" 2>/dev/null)" = true ]; }
run() { waitload; docker run --rm --name "$NAME-$1" --network none "${@:2}"; }

echo "== static"
if shellcheck -x -P "$HERE/lib" -s bash "$HERE"/sbin/efmesh-{guard,wipe,backup,alert,ban,fw-reload,secrets-init,cert,bot-pause,compose,migrate,provision-ssh} \
     "$HERE"/bootstrap/*.sh "$HERE"/test/*.sh "$HERE"/lib/common.sh; then ok "shellcheck (all shell scripts)"; else bad "shellcheck"; fi
python3 -m py_compile "$HERE/sbin/efmesh-logins" "$HERE/cloud-init/render.py" "$HERE/test/sizes.py" "$HERE/test/logins.py" && ok "python compiles" || bad "python compile"
lo=$(python3 "$HERE/test/logins.py" "$SCRATCH" 2>&1) && ok "gateway logins fit a radio (password <= 31 B, username <= 63 B); fit-public shortens init.py's 32 B efgw" || bad "login lengths (test/logins.py): $lo"
python3 "$HERE/test/sizes.py" keys "$HERE/config/size" && ok "size profiles: same keys in every size, sizing keys only" || bad "size profile keys"
python3 "$HERE/cloud-init/render.py" --check && ok "cloud-init user-data (all 4 sizes) matches host/ (render --check)" || bad "user-data stale"
python3 - "$HERE" <<'PY' && ok "YAML parses (user-data x4 sizes, compose override); sizes differ only in hostname + /etc/efmesh/size" || bad "YAML parse / size files"
import sys, yaml, pathlib
r = pathlib.Path(sys.argv[1])
docs = {}
for f in ("cloud-init/user-data.yaml", "cloud-init/user-data.yearround.yaml", "cloud-init/user-data.offseason.yaml",
          "cloud-init/user-data.offseason-2gb.yaml", "compose/compose.prod.yaml"):
    docs[f] = yaml.safe_load((r / f).read_text())
def strip(d):
    d = dict(d); d.pop("hostname")
    d["write_files"] = [w for w in d["write_files"] if w["path"] != "/etc/efmesh/size"]
    return d
fest = docs["cloud-init/user-data.yaml"]
for f, size in (("cloud-init/user-data.yearround.yaml", "yearround"), ("cloud-init/user-data.offseason.yaml", "offseason"),
                ("cloud-init/user-data.offseason-2gb.yaml", "offseason-2gb")):
    assert strip(docs[f]) == strip(fest), f"{f} differs from user-data.yaml in more than hostname/size"
    assert [w["content"] for w in docs[f]["write_files"] if w["path"] == "/etc/efmesh/size"] == [f"EFMESH_SIZE={size}\n"], f
assert [w["content"] for w in fest["write_files"] if w["path"] == "/etc/efmesh/size"] == ["EFMESH_SIZE=festival\n"]
PY
# efmesh-migrate: a dry run (the default) of every phase must not call ssh at all (a fake ssh records calls).
mkdir -p "$SCRATCH/fakebin"; printf '#!/bin/sh\necho "$*" >> "%s/ssh-calls"\n' "$SCRATCH" > "$SCRATCH/fakebin/ssh"
chmod +x "$SCRATCH/fakebin/ssh"
mig() { PATH="$SCRATCH/fakebin:$PATH" "$HERE/sbin/efmesh-migrate" "$@"; }
dry=0
for ph in plan prepare stop-old start-new retire; do
  mig --old efops@192.0.2.1 --new efops@192.0.2.2 --size offseason "$ph" -- --no-dns >/dev/null 2>&1 || dry=1
done
{ [ "$dry" = 0 ] && [ ! -e "$SCRATCH/ssh-calls" ]; } && ok "efmesh-migrate: every phase dry-runs by default, no ssh call" || bad "efmesh-migrate dry run"
{ ! mig --size huge plan >/dev/null 2>&1 && ! mig --size offseason prepare >/dev/null 2>&1 \
  && ! mig --old a --new a --size festival retire >/dev/null 2>&1; } \
  && ok "efmesh-migrate refuses an unknown size, missing --old/--new, old = new" || bad "efmesh-migrate argument checks"
# efmesh-provision-ssh: a dry run (the default) makes no ssh call; it refuses bad input; the filled
# user-data parses and holds both keys and no placeholder.
mkdir -p "$SCRATCH/prov"; P=$SCRATCH/prov
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIValidateOperatorKeyNotReal000000000000 op@test' > "$P/op.pub"
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIValidateBotHostKeyNotReal0000000000000' > "$P/bot.pub"
printf -- '-----BEGIN OPENSSH %s KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n' PRIVATE > "$P/secret"
prov() { PATH="$SCRATCH/fakebin:$PATH" "$HERE/sbin/efmesh-provision-ssh" "$@"; }
rm -f "$SCRATCH/ssh-calls"
prov --host ubuntu@192.0.2.10 --operator-pubkey "$P/op.pub" --bot-pubkey "$P/bot.pub" > "$P/dry.out" 2>&1; rc=$?
{ [ "$rc" = 0 ] && [ ! -e "$SCRATCH/ssh-calls" ] && grep -q 'DRY RUN' "$P/dry.out" \
  && grep -q '/var/lib/cloud/seed/nocloud/user-data' "$P/dry.out" && grep -q '/var/lib/cloud/seed/nocloud/meta-data' "$P/dry.out" \
  && grep -q 'cloud-init clean --logs --reboot' "$P/dry.out" && grep -q 'efops@192.0.2.10' "$P/dry.out"; } \
  && ok "efmesh-provision-ssh: dry run by default, no ssh call; shows the NoCloud seed, clean --reboot, the efops wait" \
  || bad "efmesh-provision-ssh dry run: $(tail -n 3 "$P/dry.out")"
{ ! prov --host ubuntu@192.0.2.10 --operator-pubkey "$P/secret" --bot-pubkey "$P/bot.pub" >/dev/null 2>&1 \
  && ! prov --host ubuntu@192.0.2.10 --operator-pubkey "$P/op.pub" --bot-pubkey "$P/op.pub" >/dev/null 2>&1 \
  && ! prov --host ubuntu@192.0.2.10 --size huge --operator-pubkey "$P/op.pub" --bot-pubkey "$P/bot.pub" >/dev/null 2>&1 \
  && ! prov --operator-pubkey "$P/op.pub" --bot-pubkey "$P/bot.pub" >/dev/null 2>&1 \
  && ! prov --host root@192.0.2.10 --operator-pubkey "$P/op.pub" --bot-pubkey "$P/bot.pub" >/dev/null 2>&1 \
  && [ ! -e "$SCRATCH/ssh-calls" ]; } \
  && ok "efmesh-provision-ssh refuses a secret key file, equal keys, an unknown size, no --host, root as the default user" \
  || bad "efmesh-provision-ssh argument checks"
prov --operator-pubkey "$P/op.pub" --bot-pubkey "$P/bot.pub" --print-user-data > "$SCRATCH/user-data.filled.yaml" 2>"$P/print.err"
python3 - "$SCRATCH/user-data.filled.yaml" <<'PY2' && ok "efmesh-provision-ssh --print-user-data: YAML parses, both keys in, no key placeholder, size yearround" || bad "filled user-data: $(cat "$P/print.err")"
import sys, yaml, re
t = open(sys.argv[1]).read(); d = yaml.safe_load(t)
assert not re.search(r"REPLACE_[A-Z_]*KEY", t)
u = {x["name"]: x["ssh_authorized_keys"] for x in d["users"]}
assert u["efops"] == ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIValidateOperatorKeyNotReal000000000000"], u
assert u["efbot"][0].endswith(" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIValidateBotHostKeyNotReal0000000000000"), u
assert [w["content"] for w in d["write_files"] if w["path"] == "/etc/efmesh/size"] == ["EFMESH_SIZE=yearround\n"]
PY2
if grep -rniI --exclude-dir=.git 'private[ _-]key' "$HERE" | grep -v 'test/validate.sh'; then
  bad "forbidden phrase found (use 'secret' or 'credential')"
else ok "no forbidden phrase"; fi
if grep -rnIE --exclude-dir=.git -- '-----BEGIN (RSA |EC |OPENSSH )?PRIVATE' "$HERE"; then bad "credential material committed"; else ok "no credential material in the repo"; fi
[ "${1:-}" = static ] && { echo "== $pass passed, $fail failed"; exit "$fail"; }
# nginx -t on the organiser site config (a location-only directive at server level once stopped it starting).
if run nginxt -v "$HERE/config/organiser-nginx.conf:/etc/nginx/conf.d/default.conf:ro" nginxinc/nginx-unprivileged:1.29-alpine nginx -t >/dev/null 2>&1; then
  ok "nginx -t: config/organiser-nginx.conf"; else bad "nginx -t: config/organiser-nginx.conf"; fi

echo "== nft -c (base table + vendored efmesh-broker ruleset), own netns"
run nft --cap-add NET_ADMIN -v "$HERE/host/nftables:/b:ro" -v "$HERE/vendor:/v:ro" efm-nft-tools:1 \
  sh -c 'nft -c -f /b/00-efmesh-base.nft && nft -c -f /v/nftables-efmesh.nft && nft -f /b/00-efmesh-base.nft && nft -f /v/nftables-efmesh.nft && nft -f /b/00-efmesh-base.nft && nft list tables' \
  && ok "nft -c passes, both load (twice: idempotent), tables listed" || bad "nft check"

echo "== guard + wipe date logic (Ubuntu 24.04 userland: GNU date/stat)"
run guard -v "$HERE:/k:ro" ubuntu:24.04 bash -c '
  set -e
  export EFMESH_LIB=/k/lib EFMESH_ETC=/tmp/etc EFMESH_STATE=/tmp/state EFMESH_MARKERS=/tmp/state/state EFMESH_GUARD_SKIP_SYSTEMD=1
  export EFMESH_SIZE_DIR=/k/config/size EFMESH_MEMINFO=/tmp/meminfo
  systemctl() { :; }; export -f systemctl
  echo "MemTotal:        3995000 kB" > /tmp/meminfo   # what a "4 GB" VPS reports, about 3.8 GiB
  mkdir -p /tmp/etc; echo "EFMESH_SIZE=offseason" > /tmp/etc/stack.env
  mkdir -p /tmp/etc/secrets/broker /tmp/etc/secrets/certs /tmp/state/state
  chmod 700 /tmp/etc/secrets /tmp/etc/secrets/broker; chmod 711 /tmp/etc/secrets/certs
  : > /tmp/etc/secrets/certs/.acme; chmod 600 /tmp/etc/secrets/certs/.acme
  printf "efgw:x\n" > /tmp/etc/secrets/broker/passwd; chmod 600 /tmp/etc/secrets/broker/passwd
  g=/k/sbin/efmesh-guard
  echo "#FESTIVAL_END=2027-06-27" > /tmp/etc/festival.env
  ! $g 2>/dev/null || { echo "guard started without a date"; exit 1; }
  echo "FESTIVAL_END=2027-02-30" > /tmp/etc/festival.env
  ! $g 2>/dev/null || { echo "guard accepted 2027-02-30"; exit 1; }
  echo "FESTIVAL_END=2027-06-27" > /tmp/etc/festival.env
  $g 2>&1 | grep -q "wipe due 2027-07-28T00:00:00Z" || { echo "wrong wipe date"; $g; exit 1; }
  echo "FESTIVAL_END=2020-01-01" > /tmp/etc/festival.env
  ! $g 2>/dev/null || { echo "guard started after the wipe date"; exit 1; }
  echo "FESTIVAL_END=2027-06-27" > /tmp/etc/festival.env
  chmod 644 /tmp/etc/secrets/broker/passwd
  ! $g 2>/dev/null || { echo "guard accepted a 0644 secret"; exit 1; }
  chmod 600 /tmp/etc/secrets/broker/passwd
  printf "efgw:x\ncamp-sherwood:y\n" > /tmp/etc/secrets/broker/passwd-camp; chmod 600 /tmp/etc/secrets/broker/passwd-camp
  ! $g 2>/dev/null || { echo "guard accepted the example camp"; exit 1; }
  : > /tmp/etc/secrets/broker/passwd-camp
  touch /tmp/state/state/WIPED
  ! $g 2>/dev/null || { echo "guard started after WIPED"; exit 1; }
  rm /tmp/state/state/WIPED; touch /tmp/etc/hmac.key
  ! $g 2>/dev/null || { echo "guard accepted an HMAC key on disk"; exit 1; }
  rm /tmp/etc/hmac.key
  $g 2>&1 | grep -q "size offseason" || { echo "guard did not report the size"; $g; exit 1; }
  echo "EFMESH_SIZE=" > /tmp/etc/stack.env
  ! $g 2>/dev/null || { echo "guard started without a size"; exit 1; }
  echo "EFMESH_SIZE=huge" > /tmp/etc/stack.env
  ! $g 2>/dev/null || { echo "guard accepted an unknown size"; exit 1; }
  echo "EFMESH_SIZE=festival" > /tmp/etc/stack.env
  ! $g 2>/dev/null || { echo "guard started the festival caps on a 4 GB box"; exit 1; }
  printf "EFMESH_SIZE=offseason\nTSDB_MEM=3g\n" > /tmp/etc/stack.env
  ! $g 2>/dev/null || { echo "guard accepted a size key in stack.env"; exit 1; }
  echo "EFMESH_SIZE=offseason-2gb" > /tmp/etc/stack.env
  $g 2>/dev/null || { echo "guard refused offseason-2gb on a 4 GB box"; exit 1; }
  echo "EFMESH_SIZE=yearround" > /tmp/etc/stack.env
  ! $g 2>/dev/null || { echo "guard started the yearround caps on a 4 GB box"; exit 1; }
  echo "MemTotal:        8131000 kB" > /tmp/meminfo   # an "8 GB" box
  ! $g 2>/dev/null || { echo "guard started the yearround caps on an 8 GB box"; exit 1; }
  echo "MemTotal:       11960000 kB" > /tmp/meminfo   # a "12 GB" box, about 11.4 GiB
  $g 2>&1 | grep -q "size yearround" || { echo "guard refused yearround on a 12 GB box"; $g; exit 1; }
  out=$(/k/sbin/efmesh-wipe --if-due 2>&1 || true)
  grep -q "run as root" <<<"$out" || grep -q "not due until 2027-07-28" <<<"$out" || { echo "wipe (yearround): $out"; exit 1; }
  echo "MemTotal:        3995000 kB" > /tmp/meminfo
  echo "EFMESH_SIZE=offseason" > /tmp/etc/stack.env
  $g 2>/dev/null
  # wipe --if-due before the date: a no-op that exits 0
  out=$(/k/sbin/efmesh-wipe --if-due 2>&1 || true)
  grep -q "run as root" <<<"$out" || grep -q "not due until 2027-07-28" <<<"$out" || { echo "wipe: $out"; exit 1; }
  echo guard-ok' | tail -n 1 | grep -q guard-ok && ok "guard: refuses no date, bad date, past wipe date, 0644 secret, example camp, WIPED, HMAC file, no/unknown size, festival/yearround size on 4 GB, yearround on 8 GB (ok on 12 GB), size key in stack.env; wipe due = last day 24:00 UTC + 30 d" || bad "guard/wipe logic"

echo "== efmesh-backup --restore (box move): allowlist only, size rewritten (throwaway Ubuntu container)"
run restore -v "$HERE:/k:ro" ubuntu:24.04 bash -c '
  set -e
  export EFMESH_LIB=/k/lib EFMESH_SIZE_DIR=/k/config/size EFMESH_RESTORE_SKIP_SYSTEMD=1 EFMESH_MARKERS=/tmp/markers
  r="/k/sbin/efmesh-backup --restore"
  mkdir -p /src/etc/efmesh/stages /src/etc/efmesh/secrets/broker /src/etc/efmesh/secrets/secrets /src/var/lib/efmesh
  printf "FESTIVAL_END=2027-06-27\n" > /src/etc/efmesh/festival.env
  printf "CAMP_SNI=camp-mqtt.efmesh.com\nEFMESH_SIZE=offseason\nTSDB_MEM=3g\n" > /src/etc/efmesh/stack.env
  echo "{}" > /src/etc/efmesh/stages/stages.geojson
  echo "ops@example.org" > /src/etc/efmesh/acme.email
  printf "user camp-a\n" > /src/etc/efmesh/secrets/broker/acl
  printf "camp-a:h\ncamp-b:h\n" > /src/etc/efmesh/secrets/broker/passwd-camp
  echo x > /src/etc/efmesh/secrets/secrets/efgw.pw; echo x > /src/var/lib/efmesh/efmesh.db
  ln -s /etc/shadow /src/etc/efmesh/stages/link.geojson
  good="etc/efmesh/festival.env etc/efmesh/stack.env etc/efmesh/acme.email etc/efmesh/secrets/broker/acl etc/efmesh/secrets/broker/passwd-camp"
  mkdir -p /etc/efmesh
  ! tar -C /src -czf - $good etc/efmesh/secrets/secrets/efgw.pw | $r festival 2>/dev/null || { echo "restored a non-backup path"; exit 1; }
  ! tar -C /src -czf - $good var/lib/efmesh/efmesh.db | $r festival 2>/dev/null || { echo "restored a database"; exit 1; }
  ! tar -C /src -czf - $good etc/efmesh/stages | $r festival 2>/dev/null || { echo "restored a symlink"; exit 1; }
  ! tar -C /src -czf - $good | $r huge 2>/dev/null || { echo "accepted an unknown size"; exit 1; }
  [ ! -e /etc/efmesh/festival.env ] || { echo "a refused restore wrote files"; exit 1; }
  rm /src/etc/efmesh/stages/link.geojson
  tar -C /src -czf - $good etc/efmesh/stages | $r festival 2>/dev/null
  grep -qx "EFMESH_SIZE=festival" /etc/efmesh/stack.env || { echo "size not rewritten"; exit 1; }
  ! grep -q "^TSDB_MEM=" /etc/efmesh/stack.env || { echo "size key left in stack.env"; exit 1; }
  [ -s /etc/efmesh/stages/stages.geojson ] && [ "$(cat /tmp/markers/camp-count)" = 2 ] || { echo "stages or camp count"; exit 1; }
  [ ! -e /etc/efmesh/secrets/secrets/efgw.pw ] || exit 1
  echo restore-ok' 2>&1 | tail -n 1 | grep -q restore-ok \
  && ok "restore refuses a non-backup path, a database, a symlink, an unknown size (writing nothing); sets EFMESH_SIZE, drops size keys, records camp count" \
  || bad "efmesh-backup --restore"

echo "== efmesh-logins: hashes and camp ACL accepted by a real mosquitto 2, reload by SIGHUP"
mkdir -p "$SCRATCH/etc/secrets/broker" "$SCRATCH/etc/secrets/secrets" "$SCRATCH/state" "$SCRATCH/cards"
cp "$HOME/code/efmesh-broker/config/mosquitto.conf" "$SCRATCH/etc/secrets/broker/"
# Plain listener for the test only (no TLS needed to test password hashes and ACLs).
cat > "$SCRATCH/etc/secrets/broker/test.conf" <<'EOF'
per_listener_settings true
log_type error
log_type warning
listener 1883 127.0.0.1
allow_anonymous false
password_file /mosquitto/config/passwd-camp
acl_file /mosquitto/config/acl
EOF
printf 'user efgw\ntopic write msh/EF/2/e/MediumFast/+\n' > "$SCRATCH/etc/secrets/broker/acl"
: > "$SCRATCH/etc/secrets/broker/passwd-camp"
chmod -R a+rX "$SCRATCH/etc"
waitload
docker run -d --name "$NAME-mosq" --network none -v "$SCRATCH/etc/secrets/broker:/mosquitto/config" \
  eclipse-mosquitto:2 mosquitto -c /mosquitto/config/test.conf >/dev/null
sleep 2
alive && ok "test broker running (positive control for what follows)" || bad "test broker did not start: $(docker logs "$NAME-mosq" 2>&1 | tail -n 2)"
EFMESH_ETC="$SCRATCH/etc" EFMESH_MARKERS="$SCRATCH/state" EFMESH_PROJECT=nonexistent \
  python3 "$HERE/sbin/efmesh-logins" camp-add smoketest --gateway '!0000BEEF' --card-file "$SCRATCH/cards/c.txt" 2>"$SCRATCH/add.err"
pw=$(sed -n 's/^  Password \.* //p' "$SCRATCH/cards/c.txt")
[ -n "$pw" ] && ok "camp-add wrote a card file with a password (0$(stat -f %Lp "$SCRATCH/cards/c.txt" 2>/dev/null || stat -c %a "$SCRATCH/cards/c.txt"))" || bad "camp-add: $(cat "$SCRATCH/add.err")"
grep -q "$pw" "$SCRATCH/add.err" "$SCRATCH/etc/secrets/broker/passwd-camp" "$SCRATCH/etc/secrets/broker/acl" 2>/dev/null \
  && bad "password appears in stderr or a broker file" || ok "password not in stderr, passwd-camp or acl"
[ "$(cat "$SCRATCH/state/camp-count")" = 1 ] && ok "camp count recorded" || bad "camp count"
chmod -R a+rX "$SCRATCH/etc"
docker kill --signal HUP "$NAME-mosq" >/dev/null; sleep 1
opt="$SCRATCH/opt"; mkdir -p "$opt"; printf -- '-u camp-smoketest\n-P %s\n' "$pw" > "$opt/mosquitto_pub"; chmod -R a+rX "$opt"
pubtest() { alive || { echo "BROKER-DOWN"; return 99; }; docker exec -e XDG_CONFIG_HOME=/o "$NAME-mosq" sh -c "mosquitto_pub -V mqttv5 -q 1 -h 127.0.0.1 -p 1883 -t '$1' -m x" 2>&1; }
docker cp "$opt" "$NAME-mosq:/o" >/dev/null
out=$(pubtest 'msh/EFT/2/e/MediumFast/!0000beef'); rc=$?
[ $rc = 0 ] && ok "camp login (hash made by efmesh-logins) publishes to its own gateway topic after SIGHUP" || bad "camp publish: $out"
out=$(pubtest 'msh/EFT/2/e/MediumFast/!ca0000ff'); rc=$?
{ [ $rc != 99 ] && { [ $rc != 0 ] || grep -qi 'not authori' <<<"$out"; }; } && ok "camp denied another gateway id" || bad "camp posted as another id ($out)"
EFMESH_ETC="$SCRATCH/etc" EFMESH_MARKERS="$SCRATCH/state" EFMESH_PROJECT=nonexistent \
  python3 "$HERE/sbin/efmesh-logins" camp-revoke smoketest 2>/dev/null
chmod -R a+rX "$SCRATCH/etc"
docker kill --signal HUP "$NAME-mosq" >/dev/null; sleep 1
out=$(pubtest 'msh/EFT/2/e/MediumFast/!0000beef'); rc=$?
{ [ $rc != 99 ] && [ $rc != 0 ]; } && ok "revoked camp refused after SIGHUP" || bad "revoked camp still publishes ($out)"
grep -q smoketest "$SCRATCH/etc/secrets/broker/acl" && bad "ACL block left after revoke" || ok "ACL block removed"
docker rm -f "$NAME-mosq" >/dev/null

echo "== docker compose config: efmesh-stack + compose.prod.yaml (copy in scratch; efmesh-stack untouched)"
if [ -f "$STACK/compose.yml" ]; then
  rsync -a --exclude .git --exclude node_modules --exclude .run --exclude .venv "$STACK/" "$SCRATCH/stack/"
  mkdir -p "$SCRATCH/stack/.run/secrets" "$SCRATCH/stack/.run/broker" "$SCRATCH/stack/.run/certs"
  # Dummy values only: config interpolation needs the variables to exist.
  printf 'POSTGRES_PASSWORD=x\nDATABASE_URL=x\nDATABASE_URL_API=x\nDATABASE_URL_JOBS=x\nMQTT_HOST=mqtt.efmesh.com\n' > "$SCRATCH/stack/.run/sonoran.env"
  for f in ingest.pw status.token cloudflared.token; do echo dummy > "$SCRATCH/stack/.run/secrets/$f"; done
  sed "s|^CLOUDFLARED_TAG=.*|CLOUDFLARED_TAG=2025.1.0|; s|/opt/efmesh/broker|$HOME/code/efmesh-broker|; s|/opt/efmesh/ingest|$HOME/code/efmesh-ingest|; s|/opt/efmesh/deploy|$HERE|; s|/opt/efmesh/organiser-site|$SCRATCH/organiser-site|; s|/etc/efmesh/stages/stages.geojson|$HOME/code/efmesh-ingest/config/stages.fake.geojson|" \
    "$HERE/config/stack.env.example" > "$SCRATCH/stack.env"
  echo FESTIVAL_END=2027-06-27 > "$SCRATCH/festival.env"
  sed "s|/etc/efmesh/secrets/secrets/|$SCRATCH/stack/.run/secrets/|" "$HERE/compose/compose.prod.yaml" > "$SCRATCH/prod.yaml"
  dc() { docker compose -p efmesh --project-directory "$SCRATCH/stack" --env-file "$SCRATCH/stack.env" \
         --env-file "$SCRATCH/festival.env" -f "$SCRATCH/stack/compose.yml" -f "$SCRATCH/prod.yaml" "$@"; }
  if dc config > "$SCRATCH/merged.yaml" 2>"$SCRATCH/config.err"; then
    ok "docker compose config: stack + production override merge"
    grep -q -- '--festival-end=2027-06-27' "$SCRATCH/merged.yaml" && ok "ingest gets --festival-end from festival.env" || bad "festival end not passed"
    dc config --services > "$SCRATCH/svcs"
    for s in mesh-graph backup; do grep -qx "$s" "$SCRATCH/svcs" && bad "$s would run" || ok "$s stays off (profile)"; done
    grep -qx cloudflared "$SCRATCH/svcs" && ok "cloudflared on with COMPOSE_PROFILES=access" || bad "cloudflared missing"
    grep -qx organiser "$SCRATCH/svcs" && bad "organiser would run without its profile" || ok "organiser stays off (profile)"
    grep -q -- '--heat-json=/var/lib/efmesh/internal/organiser/heat.json' "$SCRATCH/merged.yaml" \
      && ok "ingest writes heat.json into the organiser export volume" || bad "ingest --heat-json not on the export volume"
    dc --profile organiser config > "$SCRATCH/merged-org.yaml" 2>>"$SCRATCH/config.err"
    python3 - "$SCRATCH/merged-org.yaml" <<'PY' && ok "organiser: read-only, non-root, pinned, <= 32m, loopback (host net), only the export volume (ro)" || bad "organiser service shape"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
o, ing = d["services"]["organiser"], d["services"]["efmesh-ingest"]
vols = {v["target"]: v for v in o["volumes"]}
exp = vols.get("/srv/organiser-export", {})
probs = [k for k, ok in {
    "read_only": o.get("read_only") is True,
    "user": str(o.get("user", "0")).split(":")[0] not in ("0", "root", ""),
    "pinned": "@sha256:" in o["image"],
    "mem": 0 < int(o.get("mem_limit", 0)) <= 32 * 2**20,
    "net": o.get("network_mode") == "host",
    "export": exp.get("type") == "volume" and exp.get("source") == "organiser_export" and exp.get("read_only") is True,
    "all_ro": all(v.get("read_only") for v in o["volumes"]),
    "no_ingest_data": all(v.get("source") != "ingest_data" for v in o["volumes"]),
    "ingest_rw": any(v.get("source") == "organiser_export" and v["target"] == "/var/lib/efmesh/internal/organiser"
                     and not v.get("read_only") for v in ing["volumes"]),
}.items() if not ok]
probs and print(probs); sys.exit(1 if probs else 0)
PY
    python3 - "$SCRATCH/merged.yaml" <<'PY' && ok "no service publishes an internal port on 0.0.0.0" || bad "published ports"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
allowed = {"8883", "8884", "443"}
bad = []
for name, s in d["services"].items():
    for p in s.get("ports", []):
        pub, ip = str(p.get("published")), p.get("host_ip", "0.0.0.0")
        if ip not in ("127.0.0.1", "::1") and pub not in allowed:
            bad.append(f"{name}:{ip}:{pub}")
print("\n".join(bad)); sys.exit(1 if bad else 0)
PY
    echo "== size profiles: docker compose config per size, every profile that can run in production on"
    for size in yearround offseason offseason-2gb festival; do
      if dc --env-file "$HERE/config/size/$size.env" --profile access --profile organiser --profile sonoran-ingest config \
           > "$SCRATCH/size-$size.yaml" 2>>"$SCRATCH/config.err"; then ok "docker compose config renders for size $size"
      else bad "docker compose config for size $size: $(tail -n 3 "$SCRATCH/config.err")"; fi
    done
    python3 "$HERE/test/sizes.py" caps "$HERE/config/size" "$SCRATCH" \
      && ok "sizes: caps fit each budget (12 GB <= 9.6 GiB, 4 GB <= 3.2 GiB, 2 GB <= 1.6 GiB, 8 GB <= 6.4 GiB), every small-box service capped, festival unchanged (4720/5232 MiB), values reach the services" \
      || bad "size caps"
    python3 "$HERE/test/sizes.py" same "$SCRATCH" \
      && ok "sizes differ ONLY in memory caps, Postgres sizing, Sonoran workers/job ceilings, ingest batch size (ACLs, TLS, retention, wipe, privacy flags identical)" \
      || bad "sizes differ in more than sizing"
    echo FESTIVAL_END= > "$SCRATCH/festival.env"
    dc config >/dev/null 2>&1 && bad "compose accepted an empty FESTIVAL_END" || ok "compose refuses an empty FESTIVAL_END"
  else
    bad "docker compose config: $(head -n 5 "$SCRATCH/config.err")"
  fi
else
  echo "   skip: $STACK/compose.yml not found"
fi

echo "== cloud-init schema (Ubuntu 24.04 container; installs cloud-init from the Ubuntu archive)"
waitload
docker run --rm --name "$NAME-ci" -v "$HERE/cloud-init:/ci:ro" -v "$SCRATCH/user-data.filled.yaml:/filled/user-data.yaml:ro" ubuntu:24.04 bash -c \
  'apt-get update -qq >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq cloud-init >/dev/null 2>&1 && cloud-init --version && for f in /ci/user-data.yaml /ci/user-data.yearround.yaml /ci/user-data.offseason.yaml /ci/user-data.offseason-2gb.yaml /filled/user-data.yaml; do cloud-init schema --config-file $f --annotate || exit 1; done' \
  > "$SCRATCH/ci.out" 2>&1
if [ "$(grep -c 'Valid schema' "$SCRATCH/ci.out")" = 5 ]; then ok "cloud-init schema: $(grep -m1 -i 'cloud-init' "$SCRATCH/ci.out") / $(grep 'Valid schema' "$SCRATCH/ci.out" | sed 's|.*/ci/||' | tr '\n' ' ')"; else bad "cloud-init schema: $(tail -n 8 "$SCRATCH/ci.out")"; fi

echo "== $pass passed, $fail failed"
exit "$fail"
