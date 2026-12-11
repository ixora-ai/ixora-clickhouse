#!/usr/bin/env bash
# Set up the ClickHouse experiment on a running Ixora instance, in order:
#
#   1. start the ixora-clickhouse container on the instance's network
#   2. create the table analytics.events and generate its rows
#   3. create the settings profile agent_limits and the login analyst_ro
#   4. store the connection ch_ro on the instance
#   5. apply the agent clickhouse-analyst
#
# Every step can run again: the table is dropped and generated again with
# the same rows, the login gets its password from .env again, and an
# unchanged manifest applies as "unchanged". Run it from anywhere; it reads
# .env from the repository root.
#
# Environment (from .env or the shell):
#   CH_ADMIN_PASSWORD, CH_ANALYST_PASSWORD
#                  required
#   IXORA_NETWORK  the instance's network (default ixora_default)
#   COMPOSE        the compose command (default "docker compose")
#   IXORA          the CLI command and its global flags (default "ixora"),
#                  for example IXORA="ixora -i local"
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi
for var in CH_ADMIN_PASSWORD CH_ANALYST_PASSWORD; do
  if [[ -z "${!var:-}" ]]; then
    echo "Set $var in .env (copy example.env) or in the shell." >&2
    exit 1
  fi
  # sql/logins.sql puts the password inside a SQL string literal.
  if [[ ! "${!var}" =~ ^[A-Za-z0-9._~-]+$ ]]; then
    echo "$var may hold only letters, digits and - . _ ~." >&2
    exit 1
  fi
done

read -r -a compose <<<"${COMPOSE:-docker compose}"
read -r -a ixora <<<"${IXORA:-ixora}"

step() { printf '\n==> %s\n' "$*"; }

# clickhouse-client inside the container, as the admin login. The password
# stays in the container's environment.
ch_admin() {
  # shellcheck disable=SC2016
  "${compose[@]}" exec -T clickhouse sh -c \
    'clickhouse-client --user admin --password "$CLICKHOUSE_PASSWORD" --multiquery'
}

step "Start ClickHouse (network ${IXORA_NETWORK:-ixora_default})"
"${compose[@]}" up -d clickhouse
for _ in $(seq 1 60); do
  if echo "SELECT 1" | ch_admin >/dev/null 2>&1; then
    break
  fi
  sleep 2
done
echo "SELECT version()" | ch_admin

step "Create analytics.events and generate the events"
ch_admin <sql/schema.sql
ch_admin <sql/load_events.sql
echo "SELECT count() AS events FROM analytics.events" | ch_admin

step "Create the settings profile agent_limits and the login analyst_ro"
# sed replaces {analyst_password} inside the container, from its own
# environment, so the password never appears in a command line here.
# shellcheck disable=SC2016
"${compose[@]}" exec -T clickhouse sh -c \
  'sed "s/{analyst_password}/$CH_ANALYST_PASSWORD/" |
   clickhouse-client --user admin --password "$CLICKHOUSE_PASSWORD" --multiquery' \
  <sql/logins.sql

step "Store the connection ch_ro"
# Toolbox's ClickHouse source speaks HTTP and defaults to HTTPS, so the
# local server needs protocol=http and the HTTP port 8123.
if "${ixora[@]}" connections get ch_ro >/dev/null 2>&1; then
  printf '%s' "$CH_ANALYST_PASSWORD" | "${ixora[@]}" connections update ch_ro --password-stdin
else
  printf '%s' "$CH_ANALYST_PASSWORD" | "${ixora[@]}" connections add ch_ro \
    --type clickhouse --host ixora-clickhouse --port 8123 \
    --database analytics --user analyst_ro --set protocol=http --password-stdin
fi

step "Apply the agent clickhouse-analyst"
# teardown.sh archives the agent, and an archived id stays reserved. Restore
# it first so that apply can write a new version; the restore fails
# harmlessly for an id that is live or was never applied.
"${ixora[@]}" components restore clickhouse-analyst >/dev/null 2>&1 || true
# --yes lends the personal connection ch_ro to everyone who may run the
# agent, without a prompt.
"${ixora[@]}" agents apply agents/clickhouse-analyst --yes

step "Done"
echo "Try: ${ixora[*]} agents run clickhouse-analyst 'What share of visits in November ended in a purchase?'"
