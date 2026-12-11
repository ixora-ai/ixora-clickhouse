#!/usr/bin/env bash
# Remove the ClickHouse experiment from the Ixora instance and delete the
# database, in the reverse order of setup.sh: the agent, the connection
# ch_ro, and then the ixora-clickhouse container and its volume.
#
# Ixora archives an agent rather than erasing it, so its id stays reserved;
# setup.sh restores it before it applies again.
#
# A step that fails is reported and the script goes on, so it also cleans up
# after a partial setup. Environment: as for setup.sh (COMPOSE, IXORA).
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 1

if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi
read -r -a compose <<<"${COMPOSE:-docker compose}"
read -r -a ixora <<<"${IXORA:-ixora}"

failed=0
run() {
  echo "+ $*"
  "$@" || { echo "  (failed, continuing)" >&2; failed=1; }
}

run "${ixora[@]}" agents delete clickhouse-analyst
run "${ixora[@]}" connections remove ch_ro
run "${compose[@]}" down -v

if ((failed)); then
  echo "Some steps failed; see the messages above." >&2
  exit 1
fi
echo "ixora-clickhouse removed."
