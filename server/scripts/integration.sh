#!/usr/bin/env bash
# Runs the PostgreSQL-backed store tests against a throw-away database.
#
# Requires Docker and the compose database to be up:
#   docker compose -f infra/compose.yaml up -d postgres
#   bash server/scripts/integration.sh
#
# The database is created, migrated with the real runner, used by `go test -tags
# integration` and dropped again. Nothing touches an existing schema.
set -euo pipefail

container="${CAMPUSCORE_PG_CONTAINER:-campuscore-local-postgres-1}"
password="${CAMPUSCORE_PG_PASSWORD:-campuscore_local_only}"
db="cc_it_$$"
server_dir="$(cd "$(dirname "$0")/.." && pwd)"
repo_dir="$(cd "$server_dir/.." && pwd)"

host_path() { ( cd "$1" && { pwd -W 2>/dev/null || pwd; } ); }

go_pg_host="${CAMPUSCORE_TEST_PG_HOST:-host.docker.internal}"
go_pg_port="${CAMPUSCORE_TEST_PG_PORT:-54329}"

drop_db() {
  docker exec -e PGUSER=campuscore "$container" psql -X -d postgres -qc "DROP DATABASE IF EXISTS $db" >/dev/null 2>&1 || true
}

# One package list for every runner. New packages must be added here, so the local
# script and CI always test the same set.
packages=(
  ./internal/trial ./internal/branch ./internal/tenant ./internal/entitlement
  ./internal/device ./internal/support ./internal/release ./internal/consoleapi
  ./internal/sync ./internal/ledger ./internal/fees ./internal/receiptblock ./internal/students
  ./internal/admissions ./internal/academics ./internal/timetable ./internal/exam ./internal/quran ./internal/staff ./internal/workload ./internal/payroll ./internal/transport ./internal/stores ./internal/library ./internal/safety ./internal/consent ./internal/principal ./internal/public ./internal/ai ./internal/semantic ./internal/lifecycle ./internal/cost ./internal/multi-branch ./internal/hostel ./internal/go-live ./internal/customisation_studio

  ./internal/imports ./internal/attendance ./internal/parent ./internal/teacher
  ./internal/notify ./internal/gate ./internal/brand ./internal/aigateway ./internal/ownerdraw
  ./internal/fees_accounts_and_cash ./internal/desktop_workspace ./internal/offline_platform_layer
)

provided_url="${CAMPUSCORE_TEST_DATABASE_URL:-}"
if [ -n "$provided_url" ]; then
  # CI supplies a migrated service database and a local Go toolchain.
  echo "== integration tests (provided database) =="
  ( cd "$server_dir" && CAMPUSCORE_TEST_DATABASE_URL="$provided_url" \
    go test -tags integration -count=1 -v "${packages[@]}" )
  exit 0
fi

docker exec -e PGUSER=campuscore "$container" psql -X -d postgres -qc "CREATE DATABASE $db"
trap drop_db EXIT

MSYS_NO_PATHCONV=1 docker exec "$container" rm -rf /cc_it
MSYS_NO_PATHCONV=1 docker cp "$(host_path "$repo_dir/database")" "$container:/cc_it"
# The same checksum runner as production, against the throw-away database.
MSYS_NO_PATHCONV=1 docker exec -e PGUSER=campuscore -e PGDATABASE="$db" "$container" \
  bash /cc_it/platform/migrate.sh "$db" /cc_it/platform /cc_it/tenant

echo "== integration tests (docker) =="
MSYS_NO_PATHCONV=1 docker run --rm \
  -v "$(host_path "$server_dir"):/src" -w /src \
  -v "$(host_path "$repo_dir"):/repo:ro" \
  -e CAMPUSCORE_REPO_ROOT=/repo \
  -e CAMPUSCORE_TEST_DATABASE_URL="postgres://campuscore:${password}@${go_pg_host}:${go_pg_port}/${db}?sslmode=disable" \
  golang:1.27 go test -tags integration -count=1 -v "${packages[@]}"
