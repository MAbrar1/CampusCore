#!/usr/bin/env bash
# DAT-01 acceptance: the migration runner is idempotent and refuses a changed migration.
# Runs against the PostgreSQL named by the libpq environment variables.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
runner="$here/platform/migrate.sh"
db="cc_migrate_test_$$"
fails=0

report() { if [ "$2" = 0 ]; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

psql -X -q -d "${PGDATABASE:-postgres}" -c "DROP DATABASE IF EXISTS $db" >/dev/null
psql -X -q -d "${PGDATABASE:-postgres}" -c "CREATE DATABASE $db" >/dev/null
cleanup() { psql -X -q -d "${PGDATABASE:-postgres}" -c "DROP DATABASE IF EXISTS $db" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# 1. First run applies everything.
if bash "$runner" "$db" "$here/platform" "$here/tenant" >/dev/null 2>&1; then report "first run applies all migrations" 0; else report "first run applies all migrations" 1; fi

# 2. Second run is a no-op (idempotent).
second="$(bash "$runner" "$db" "$here/platform" "$here/tenant" 2>&1)" && rc=0 || rc=$?
if [ "$rc" = 0 ] && echo "$second" | grep -q "0 applied"; then report "second run is idempotent" 0; else report "second run is idempotent" 1; fi

# 3. A changed migration aborts with exit 2 and nothing new is applied.
psql -X -q -d "$db" -c "UPDATE public.cc_schema_migrations SET checksum = 'deadbeef' WHERE filename = 'platform/001_platform_core.sql'" >/dev/null
mismatch="$(bash "$runner" "$db" "$here/platform" "$here/tenant" 2>&1)" && rc=0 || rc=$?
if [ "$rc" = 2 ] && echo "$mismatch" | grep -q "CHECKSUM MISMATCH"; then report "checksum mismatch aborts" 0; else report "checksum mismatch aborts" 1; fi

# 4. The run recorded every migration file exactly once.
files=$(ls "$here"/platform/*.sql "$here"/tenant/*.sql | wc -l | tr -d ' ')
rows=$(psql -X -q -tA -d "$db" -c "SELECT count(*) FROM public.cc_schema_migrations")
if [ "$files" = "$rows" ]; then report "all $files migrations recorded once" 0; else report "all migrations recorded once (files=$files rows=$rows)" 1; fi

if [ "$fails" -ne 0 ]; then echo "RESULT: FAILED ($fails)"; exit 1; fi
echo "RESULT: MIGRATIONS OK"
