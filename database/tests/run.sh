#!/usr/bin/env bash
# Applies every migration to a throw-away PostgreSQL database through the checksum
# runner, then runs the invariants and the migration-runner tests.
# Usage: PGHOST=... PGPORT=... PGUSER=... PGPASSWORD=... bash database/tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"; db="cc_test_$$"
psql -X -qc "CREATE DATABASE $db"
trap 'psql -X -qc "DROP DATABASE IF EXISTS $db" >/dev/null' EXIT

# DAT-01: migrations go through the runner, which records a checksum per file and refuses
# to re-apply a changed one.
bash "$here/platform/migrate.sh" "$db" "$here/platform" "$here/tenant" | sed 's/^/  /'
echo "PASS migrations apply cleanly"

# Every psql test file runs on its own. A file fails when psql exits non-zero OR when its
# output contains a SQL error (ERROR/FATAL/PANIC), even if the file printed no FAIL line.
# The SQL files turn ON_ERROR_STOP off so their PL/pgSQL expect_fail helpers can catch
# intentional errors, so the output scan is the gate that keeps real errors from passing.
sql_failed=0
out=""
# Order matters: tenant_platform_tests.sql seeds the shared fixtures and the
# later files build on them.
sql_files=(
  tenant_platform_tests.sql cashier_vault_tests.sql sync_inbox_tests.sql
  closed_day_tests.sql admissions_tests.sql payroll_tests.sql transport_tests.sql
  stores_tests.sql library_tests.sql safety_tests.sql consent_tests.sql
  principal_tests.sql public_tests.sql ai_tests.sql lifecycle_tests.sql
  rls_grants_tests.sql cost_tests.sql multi_branch_tests.sql hostel_tests.sql
  go_live_tests.sql import_undo_tests.sql setup_readiness_tests.sql
)
for name in "${sql_files[@]}"; do
  file="$here/tests/$name"
  if [ ! -f "$file" ]; then
    echo "FAIL $name: test file is missing"
    sql_failed=1
    continue
  fi
  set +e
  result="$(psql -X -q -v ON_ERROR_STOP=1 -d "$db" -f "$file" 2>&1)"
  status=$?
  set -e
  out="${out}"$'\n'"${result}"
  if [ "$status" -ne 0 ]; then
    echo "FAIL $name: psql exited with status $status"
    sql_failed=1
  fi
  errors="$(printf '%s\n' "$result" | grep -E '(^|:)[[:space:]]*(ERROR|FATAL|PANIC):' || true)"
  if [ -n "$errors" ]; then
    echo "FAIL $name: SQL error reported"
    printf '%s\n' "$errors" | sed -E 's/^psql:[^ ]+ NOTICE:  //' | sed 's/^/  /'
    sql_failed=1
  fi
done
printf '%s\n' "$out" | grep -E "PASS|FAIL" | sed -E 's/^psql:[^ ]+ NOTICE:  //' || true

# Local SQLite workspace checks. `python3` is not present on every machine (Windows ships
# a Store stub that exits non-zero), so the interpreter is selectable and the skip is
# printed rather than hidden.
python_bin="${PYTHON:-python3}"
if command -v "$python_bin" >/dev/null 2>&1; then
  "$python_bin" "$here/tests/local_tests.py"
else
  echo "SKIP local SQLite checks: no '$python_bin' on PATH (run with PYTHON=python)"
fi

# DAT-01 acceptance: idempotent re-run and checksum-mismatch abort.
bash "$here/tests/migration_tests.sh"

if [ "$sql_failed" -ne 0 ] || printf '%s\n' "$out" | grep -q "FAIL"; then
  echo "RESULT: FAILED"
  exit 1
fi
echo "RESULT: ALL PASSED ($(printf '%s\n' "$out" | grep -c PASS) postgres checks)"
