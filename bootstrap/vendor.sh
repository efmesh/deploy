#!/usr/bin/env bash
# Refresh vendor/ from the local efmesh-broker repo and print the new commit and sha256 for VENDORED.txt.
# Run on the operator's machine, never on the VPS.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
broker=${EFMESH_BROKER_DIR:-$HOME/code/efmesh-broker}
if [ -n "$(git -C "$broker" status --porcelain -- deploy/nftables-efmesh.nft)" ]; then
  echo "efmesh-broker has uncommitted changes to the ruleset; commit them first" >&2
  exit 1
fi
install -m 0644 "$broker/deploy/nftables-efmesh.nft" "$here/vendor/nftables-efmesh.nft"
echo "commit: $(git -C "$broker" rev-parse HEAD)"
echo "sha256: $(shasum -a 256 "$here/vendor/nftables-efmesh.nft" | cut -d' ' -f1)"
echo "Update vendor/VENDORED.txt with these two lines, then re-run test/validate.sh."
