#!/usr/bin/env bash
# ok/bad/skip always return 0, so "test && ok || bad" is a safe if-then-else in this file.
# shellcheck disable=SC2015
# EF Mesh post-deploy smoke test. READ-MOSTLY: it publishes a few junk MQTT messages (gateway id
# !00000000, payload "efmesh-smoke") that ingest drops as undecryptable. No radio, nothing else changes.
#
# From the operator's machine (needs mosquitto_pub/sub, openssl, curl):
#   test/smoke.sh --efgw-pw-file ~/efmesh/efgw.pw \
#                 --camp camp-smoketest --camp-gw '!0000beef' --camp-pw-file ~/efmesh/smoketest.pw
# On the VPS, over ssh (adds the host-only checks; reads passwords from /etc/efmesh/secrets as root):
#   ssh efops@mqtt.efmesh.com sudo /opt/efmesh/deploy/test/smoke.sh --on-host
#
# Make the smoke camp first, with a card file you then copy the password out of into a 0600 file:
#   sudo efmesh-logins camp-add smoketest --gateway '!0000beef' --card-file /root/cards/smoketest.txt
# and revoke it afterwards: sudo efmesh-logins camp-revoke smoketest
#
# Overrides (also for a local rehearsal against a test broker): --host, --camp-host, --cafile,
# --sonoran-url, --site-url, --no-dns. Exit status = number of failed checks.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
HOST=mqtt.efmesh.com
CAMP_HOST=camp-mqtt.efmesh.com
SONORAN_URL=https://s.efmesh.com/
SITE_URL=https://efmesh.com/
ORG_URL=''   # e.g. https://org.efmesh.com/heat.html once the organiser Access app exists (docs/ORGANISER.md)
CAFILE=$HERE/vendor/isrg-root-x1.pem
EFGW_PW_FILE='' CAMP='' CAMP_GW='' CAMP_PW_FILE='' ON_HOST=0 DNS=1
while [ $# -gt 0 ]; do
  case "$1" in
    --host) HOST=$2; shift ;;
    --camp-host) CAMP_HOST=$2; shift ;;
    --cafile) CAFILE=$2; shift ;;
    --sonoran-url) SONORAN_URL=$2; shift ;;
    --site-url) SITE_URL=$2; shift ;;
    --org-url) ORG_URL=$2; shift ;;
    --efgw-pw-file) EFGW_PW_FILE=$2; shift ;;
    --camp) CAMP=$2; shift ;;
    --camp-gw) CAMP_GW=$2; shift ;;
    --camp-pw-file) CAMP_PW_FILE=$2; shift ;;
    --on-host) ON_HOST=1 ;;
    --no-dns) DNS=0 ;;
    *) sed -n '2,20p' "$0"; exit 2 ;;
  esac
  shift
done

command -v timeout >/dev/null || timeout() { # macOS without coreutils
  local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
for c in mosquitto_pub mosquitto_sub openssl curl dig; do
  command -v "$c" >/dev/null || { echo "missing $c (macOS: brew install mosquitto bind)"; exit 2; }
done

pass=0 fail=0
ok()  { pass=$((pass + 1)); printf 'ok    %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL  %s\n' "$*"; }
skip(){ printf 'skip  %s\n' "$*"; }

# Credentials go to mosquitto_pub/sub through their per-user options file ($XDG_CONFIG_HOME/mosquitto_pub,
# one option per line), in a private temp dir removed on exit: never in argv, env or a log.
TMP=$(mktemp -d "${TMPDIR:-/tmp}/efmesh-smoke.XXXXXX"); chmod 0700 "$TMP"
trap 'rm -rf "$TMP"' EXIT
creds() { # creds USER PWFILE -> writes options files for both clients
  local pw; pw=$(head -n 1 "$2" | tr -d '\r\n')
  printf -- '-u %s\n-P %s\n' "$1" "$pw" > "$TMP/mosquitto_pub"
  cp "$TMP/mosquitto_pub" "$TMP/mosquitto_sub"; chmod 0600 "$TMP"/mosquitto_*
}
nocreds() { : > "$TMP/mosquitto_pub"; : > "$TMP/mosquitto_sub"; }
mpub() { XDG_CONFIG_HOME=$TMP timeout 15 mosquitto_pub -V mqttv5 -q 1 --cafile "$CAFILE" -m efmesh-smoke "$@" 2>&1; }
msub() { XDG_CONFIG_HOME=$TMP timeout 15 mosquitto_sub -V mqttv5 --cafile "$CAFILE" -C 1 -W 5 "$@" 2>&1; }
tcp_open() { timeout 4 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }

echo "== EF Mesh smoke test: $HOST ($(date -u +%FT%TZ))"

# --- DNS -------------------------------------------------------------------------------------------
if [ "$DNS" = 1 ]; then
  for n in "$HOST" "$CAMP_HOST"; do
    a=$(dig +short A "$n" 2>/dev/null | tail -n 1)
    [ -n "$a" ] && ok "DNS A $n -> $a" || bad "DNS A $n missing"
    aaaa=$(dig +short AAAA "$n" 2>/dev/null | tail -n 1)
    [ -n "$aaaa" ] && ok "DNS AAAA $n -> $aaaa" || skip "DNS AAAA $n (none; fine if IPv6 is off)"
  done
  [ "$(dig +short A "$HOST" | tail -n 1)" = "$(dig +short A "$CAMP_HOST" | tail -n 1)" ] \
    && ok "mqtt and camp-mqtt point at the same box" || bad "mqtt and camp-mqtt differ"
fi

# --- TLS: every MQTT entry point chains to ISRG Root X1 ONLY (what the EF firmware pins) -------------
for t in "$HOST:8883:$HOST" "$HOST:8884:$HOST" "$HOST:443:$CAMP_HOST"; do
  IFS=: read -r h p sni <<<"$t"
  out=$(timeout 15 openssl s_client -connect "$h:$p" -servername "$sni" -verify_hostname "$sni" \
        -CAfile "$CAFILE" -verify_return_error </dev/null 2>&1)
  if grep -q 'Verify return code: 0' <<<"$out"; then
    if grep -q 'Server public key is [0-9]* bit' <<<"$out" && ! grep -qi 'ecdsa\|id-ecPublicKey' <<<"$out"; then
      ok "TLS $h:$p SNI $sni: RSA leaf, chains to ISRG Root X1, hostname ok"
    else ok "TLS $h:$p SNI $sni chains to ISRG Root X1 (check key type by hand)"; fi
  else bad "TLS $h:$p SNI $sni: $(grep -m1 -E 'Verify return code|errno|error' <<<"$out")"; fi
done

# --- Public login (efgw) on 8883 --------------------------------------------------------------------
if [ -n "$EFGW_PW_FILE" ]; then
  creds efgw "$EFGW_PW_FILE"
  out=$(mpub -h "$HOST" -p 8883 -t 'msh/EF/2/e/MediumFast/!00000000'); rc=$?
  [ $rc = 0 ] && ok "efgw may publish msh/EF/2/e/MediumFast/+" || bad "efgw publish to an allowed topic: $out"
  for t in 'msh/EF/2/e/PKI/!00000000' 'msh/EF/2/e/my-squad/!00000000' 'msh/EF/2/map/!00000000' \
           'msh/EFT/2/e/MediumFast/!00000000' 'msh/EF/2/json/MediumFast/!00000000'; do
    out=$(mpub -h "$HOST" -p 8883 -t "$t"); rc=$?
    { [ $rc != 0 ] || grep -qi 'not authori' <<<"$out"; } && ok "efgw denied: $t" || bad "efgw could publish $t"
  done
  out=$(msub -h "$HOST" -p 8883 -t 'msh/#'); rc=$?
  { [ $rc != 0 ] || grep -qi 'denied\|not authori' <<<"$out"; } && ok "efgw cannot subscribe" || bad "efgw subscribed to msh/#: $out"
  out=$(mpub -h "$HOST" -p 8884 -t 'msh/EF/2/e/MediumFast/!00000000'); rc=$?
  [ $rc != 0 ] && ok "efgw refused on camp port 8884" || bad "efgw logged in on 8884"
else skip "efgw checks (no --efgw-pw-file)"; fi

nocreds
out=$(mpub -h "$HOST" -p 8883 -t 'msh/EF/2/e/MediumFast/!00000000'); rc=$?
[ $rc != 0 ] && ok "anonymous refused on 8883" || bad "anonymous publish accepted on 8883"

# --- Camp login on 8884 and on 443 (SNI camp-mqtt) ------------------------------------------------
if [ -n "$CAMP" ] && [ -n "$CAMP_PW_FILE" ] && [ -n "$CAMP_GW" ]; then
  creds "$CAMP" "$CAMP_PW_FILE"
  out=$(mpub -h "$HOST" -p 8884 -t "msh/EFT/2/e/MediumFast/$CAMP_GW"); rc=$?
  [ $rc = 0 ] && ok "$CAMP publishes on 8884 as its own gateway $CAMP_GW" || bad "$CAMP on 8884: $out"
  out=$(mpub -h "$CAMP_HOST" -p 443 -t "msh/EFT/2/e/forest-chat/$CAMP_GW"); rc=$?
  [ $rc = 0 ] && ok "$CAMP publishes via $CAMP_HOST:443 (SNI fallback)" || bad "$CAMP via 443: $out"
  out=$(mpub -h "$HOST" -p 8884 -t 'msh/EFT/2/e/MediumFast/!ca0000ff'); rc=$?
  { [ $rc != 0 ] || grep -qi 'not authori' <<<"$out"; } && ok "$CAMP denied another gateway's id" || bad "$CAMP posted as !ca0000ff"
  out=$(mpub -h "$HOST" -p 8884 -t 'msh/EF/2/e/PKI/!00000000'); rc=$?
  { [ $rc != 0 ] || grep -qi 'not authori' <<<"$out"; } && ok "$CAMP denied PKI" || bad "$CAMP could publish PKI"
  out=$(mpub -h "$HOST" -p 8883 -t "msh/EFT/2/e/MediumFast/$CAMP_GW"); rc=$?
  [ $rc != 0 ] && ok "$CAMP refused on public port 8883" || bad "$CAMP logged in on 8883"
else skip "camp checks (need --camp, --camp-gw, --camp-pw-file)"; fi

# --- Nothing else is reachable ---------------------------------------------------------------------
for p in 1883 8885 8787 8000 8080 8443 5432 9001 20241; do
  tcp_open "$HOST" "$p" && bad "port $p is reachable from outside" || ok "port $p closed from outside"
done
tcp_open "$HOST" 22 && ok "ssh reachable (22)" || bad "ssh not reachable"

# --- Web: Sonoran behind auth, no crowd data anywhere public --------------------------------------
code=$(curl -s -o /dev/null -m 15 -w '%{http_code} %{redirect_url}' "$SONORAN_URL")
case "$code" in
  302*cloudflareaccess.com*|401*|403*) ok "Sonoran requires auth ($code)" ;;
  *) bad "Sonoran at $SONORAN_URL answered '$code' without auth" ;;
esac
if [ -n "$ORG_URL" ]; then
  for u in "$ORG_URL" "${ORG_URL%/*}/data/heat.json"; do
    code=$(curl -s -o /dev/null -m 15 -w '%{http_code} %{redirect_url}' "$u")
    case "$code" in
      302*cloudflareaccess.com*|401*|403*) ok "organiser page requires auth ($code): $u" ;;
      *) bad "organiser $u answered '$code' without auth" ;;
    esac
  done
else skip "organiser host (no --org-url)"; fi
for u in "${SITE_URL}busy.json" "${SITE_URL}data/busy.json" "${SITE_URL}data/flow.json" "${SITE_URL}flow.html" \
         "${SITE_URL}heat.html" "${SITE_URL}data/heat.json" "${SITE_URL}heat.json" "${SITE_URL}talk/data/heat.json" \
         "https://$HOST/busy.json" "https://$HOST/data/flow.json" "https://$HOST/flow.html" \
         "https://$HOST/heat.html" "https://$HOST/data/heat.json"; do
  c=$(curl -s -o /dev/null -m 15 -w '%{http_code}' "$u")
  [ "$c" = 200 ] && bad "crowd/organiser data is public: $u" || ok "not public ($c): $u"
done
c=$(curl -s -o /dev/null -m 15 -w '%{http_code}' "$SITE_URL")
[ "$c" = 200 ] && ok "site $SITE_URL up" || bad "site $SITE_URL answered $c"

# --- On the VPS only -----------------------------------------------------------------------------
if [ "$ON_HOST" = 1 ]; then
  echo "== host checks"
  S=/etc/efmesh/secrets
  [ "$(id -u)" = 0 ] || { bad "--on-host needs root"; exit "$fail"; }
  /usr/local/sbin/efmesh-guard >/dev/null 2>&1 && ok "efmesh-guard passes" || bad "efmesh-guard refuses (run it for details)"
  systemctl is-active --quiet efmesh-stack.service && ok "efmesh-stack active" || bad "efmesh-stack not active"
  for t in efmesh-wipe.timer efmesh-backup.timer efmesh-sonoran-cleanup.timer certbot.timer; do
    systemctl is-active --quiet "$t" && ok "$t active" || bad "$t not active"
  done
  ss -Hltn | awk '{print $4}' | grep -Eq '(^|[^0-9.])(0\.0\.0\.0|\*|\[::\]):(8787|8000|8080|8090|8885|5432|8443)$' \
    && bad "an internal port listens on all interfaces: $(ss -Hltn | awk '{print $4}' | grep -E ':(8787|8000|8080|8090|8885|5432|8443)$' | tr '\n' ' ')" \
    || ok "internal ports (8787 status, 8000 Sonoran, 8090 organiser, 8885, 8443, 5432) are loopback/namespace only"
  # Positive control first: a message published as efgw reaches a raw reader (ingest login). Then the
  # sonoran login must NOT get the same raw topic (it reads only the sanitized msh/EFS; PREFLIGHT P6).
  if [ -r "$S/secrets/efgw.pw" ] && [ -r "$S/secrets/ingest.pw" ] && [ -r "$S/secrets/sonoran.pw" ]; then
    creds ingest "$S/secrets/ingest.pw"
    msub -h "$HOST" -p 8883 -t 'msh/EF/2/e/Weather/!00000000' > "$TMP/got" & sp=$!
    sleep 2
    creds efgw "$S/secrets/efgw.pw"   # the subscriber already read its options file
    mpub -h "$HOST" -p 8883 -t 'msh/EF/2/e/Weather/!00000000' >/dev/null
    wait "$sp"
    grep -q efmesh-smoke "$TMP/got" && ok "positive control: efgw publish reached a reader" || bad "positive control: nothing received"
    creds sonoran "$S/secrets/sonoran.pw"
    msub -h "$HOST" -p 8883 -t 'msh/EF/2/e/Weather/!00000000' > "$TMP/got2" & sp=$!
    sleep 2
    creds efgw "$S/secrets/efgw.pw"
    mpub -h "$HOST" -p 8883 -t 'msh/EF/2/e/Weather/!00000000' >/dev/null
    wait "$sp"
    grep -q efmesh-smoke "$TMP/got2" && bad "sonoran login received a RAW msh/EF message" || ok "sonoran login gets no raw msh/EF traffic"
    creds efgw "$S/secrets/efgw.pw"
    mpub -h "$HOST" -p 8883 -t 'msh/EFS/2/e/Weather/!00707562' | grep -qi "not authori" \
      && ok "efgw cannot write the sanitized root msh/EFS" || bad "efgw may write msh/EFS"
    creds efgw "$S/secrets/efgw.pw"
    mpub -h "$HOST" -p 8883 -t 'msh/EF/2/e/PKI/!00000000' >/dev/null
  else skip "broker positive control (no efgw/ingest/sonoran password files)"; fi
  tok=$(head -n 1 "$S/secrets/status.token" 2>/dev/null)
  if [ -n "$tok" ]; then
    c=$(printf 'header = "Authorization: Bearer %s"\n' "$tok" | curl -s -o /dev/null -m 5 -w '%{http_code}' -K - http://127.0.0.1:8787/busy)
    case "$c" in 200|503) ok "status endpoint answers on loopback ($c)";; *) bad "status endpoint: $c";; esac
    c=$(curl -s -o /dev/null -m 5 -w '%{http_code}' http://127.0.0.1:8787/busy)
    [ "$c" = 401 ] && ok "status endpoint refuses without the token" || bad "status endpoint without token: $c"
  fi
  bad_perm=$(find "$S" -type f ! -perm 0600 ! -perm 0400 2>/dev/null | head -n 3)
  [ -z "$bad_perm" ] && ok "every file under $S is 0600" || bad "not 0600: $bad_perm"
  # The ingest volume (DB + internal busy JSON) is mounted into efmesh-ingest and nothing else.
  others=$(docker ps -q --filter label=com.docker.compose.project=efmesh | while read -r id; do
    svc=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$id")
    [ "$svc" = efmesh-ingest ] && continue
    docker inspect -f '{{range .Mounts}}{{.Name}} {{end}}' "$id" | grep -qw efmesh_ingest_data && echo "$svc"
  done)
  [ -z "$others" ] && ok "ingest data volume mounted only into efmesh-ingest" || bad "ingest data volume also in: $others"
  # The organiser export (heat.json only) is mounted into efmesh-ingest and the organiser server, nothing else.
  others=$(docker ps -q --filter label=com.docker.compose.project=efmesh | while read -r id; do
    svc=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$id")
    case "$svc" in efmesh-ingest|organiser) continue ;; esac
    docker inspect -f '{{range .Mounts}}{{.Name}} {{end}}' "$id" | grep -qw efmesh_organiser_export && echo "$svc"
  done)
  [ -z "$others" ] && ok "organiser export volume mounted only into efmesh-ingest and organiser" || bad "organiser export volume also in: $others"
  journalctl -u efmesh-stack --since -1h 2>/dev/null | grep -Eq '![0-9a-f]{8}' && bad "node ids in the stack unit's journal" || ok "no node ids in the stack unit's journal"
fi

echo "== $pass passed, $fail failed"
exit "$fail"
