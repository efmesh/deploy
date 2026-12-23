# shellcheck shell=bash
# Sourced: the variables are used by the scripts that source this file.
# shellcheck disable=SC2034
# Shared helpers for the EF Mesh VPS scripts. Installed to /usr/local/lib/efmesh/common.sh.
# Every path and name the scripts rely on is here, so one file says what the host looks like.

EFMESH_ETC=${EFMESH_ETC:-/etc/efmesh}
EFMESH_SECRETS=${EFMESH_SECRETS:-$EFMESH_ETC/secrets}
EFMESH_STATE=${EFMESH_STATE:-/var/lib/efmesh}
EFMESH_MARKERS=${EFMESH_MARKERS:-$EFMESH_STATE/state}
EFMESH_OPT=${EFMESH_OPT:-/opt/efmesh}
EFMESH_STACK_DIR=${EFMESH_STACK_DIR:-$EFMESH_OPT/stack}
EFMESH_DEPLOY_DIR=${EFMESH_DEPLOY_DIR:-$EFMESH_OPT/deploy}
# The stack's .run/ IS /etc/efmesh/secrets (symlink made by efmesh-secrets-init). Its layout is the
# stack's (efmesh-stack scripts/init.py): broker/ certs/ secrets/ sonoran.env.
EFMESH_BROKER_CONF=$EFMESH_SECRETS/broker
EFMESH_CERTS=$EFMESH_SECRETS/certs
EFMESH_PW=$EFMESH_SECRETS/secrets
EFMESH_PROJECT=${EFMESH_PROJECT:-efmesh}
EFMESH_LOG_DIR=${EFMESH_LOG_DIR:-/var/log/efmesh}
FESTIVAL_ENV=${FESTIVAL_ENV:-$EFMESH_ETC/festival.env}
STACK_ENV=${STACK_ENV:-$EFMESH_ETC/stack.env}
# Size profiles (docs/COST.md "Two sizes"): config/size/<name>.env in this kit.
EFMESH_SIZES="yearround offseason offseason-2gb festival"
EFMESH_SIZE_DIR=${EFMESH_SIZE_DIR:-$EFMESH_DEPLOY_DIR/config/size}

log()  { printf '%s %s: %s\n' "$(date -u +%FT%TZ)" "${0##*/}" "$*" >&2; }
die()  { log "ERROR: $*"; exit 1; }

# EFMESH_SIZE from stack.env, read as data (not sourced). Prints it if it names a known profile file.
efmesh_size() {
  local v
  v=$(sed -n 's/^EFMESH_SIZE=\([a-z0-9-]*\)[[:space:]]*$/\1/p' "$STACK_ENV" 2>/dev/null | tail -n 1)
  [ -n "$v" ] || { log "EFMESH_SIZE is not set in $STACK_ENV (one of: $EFMESH_SIZES)"; return 1; }
  case " $EFMESH_SIZES " in *" $v "*) ;; *) log "EFMESH_SIZE=$v is not one of: $EFMESH_SIZES"; return 1 ;; esac
  [ -r "$EFMESH_SIZE_DIR/$v.env" ] || { log "missing size profile $EFMESH_SIZE_DIR/$v.env"; return 1; }
  printf '%s\n' "$v"
}

# docker compose for the stack, always with the production override and env files. The size profile is
# the LAST env file, so its values win. Without a valid size it still runs (stack defaults), so that stop,
# `ps` and efmesh-wipe never depend on it; efmesh-guard refuses to START without one.
efmesh_compose() {
  local size sizefile=()
  if size=$(efmesh_size 2>/dev/null); then
    sizefile=(--env-file "$EFMESH_SIZE_DIR/$size.env")
  else
    log "warning: no valid EFMESH_SIZE in $STACK_ENV: running compose with the stack's default sizes"
  fi
  docker compose --project-name "$EFMESH_PROJECT" \
    --project-directory "$EFMESH_STACK_DIR" \
    --env-file "$STACK_ENV" --env-file "$FESTIVAL_ENV" "${sizefile[@]}" \
    -f "$EFMESH_STACK_DIR/compose.yml" \
    -f "$EFMESH_DEPLOY_DIR/compose/compose.prod.yaml" "$@"
}

# Reads FESTIVAL_END (the festival's LAST day, YYYY-MM-DD, as efmesh-ingest's --festival-end) from
# festival.env without sourcing it (the file is data, not code). Prints it; fails on anything else.
festival_end() {
  local v
  [ -r "$FESTIVAL_ENV" ] || { log "missing $FESTIVAL_ENV"; return 1; }
  v=$(sed -n 's/^FESTIVAL_END=\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}\)[[:space:]]*$/\1/p' "$FESTIVAL_ENV" | tail -n 1)
  [ -n "$v" ] || { log "FESTIVAL_END=YYYY-MM-DD not set in $FESTIVAL_ENV"; return 1; }
  date -u -d "$v" +%F >/dev/null 2>&1 || { log "FESTIVAL_END=$v is not a date"; return 1; }
  [ "$(date -u -d "$v" +%F)" = "$v" ] || { log "FESTIVAL_END=$v is not a real date"; return 1; }
  printf '%s\n' "$v"
}

# Epoch seconds when raw data must be gone: the end of the last day (24:00 UTC) + 30 days.
# Same rule as efmesh-ingest purge.parse_festival_end + Config.retention_days.
wipe_due_epoch() {
  local end
  end=$(festival_end) || return 1
  echo $(( $(date -u -d "$end + 1 day" +%s) + 30 * 86400 ))
}
