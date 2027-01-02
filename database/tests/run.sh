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

# Every SQL test file runs in the same database. psql can exit 0 after a SQL error
# when ON_ERROR_STOP is off, so check both the exit status and captured error lines.
sql_tests=(
  tenant_platform_tests.sql
  cashier_vault_tests.sql
  sync_inbox_tests.sql
  closed_day_tests.sql
  admissions_tests.sql
  payroll_tests.sql
  transport_tests.sql
  stores_tests.sql
  library_tests.sql
  safety_tests.sql
  consent_tests.sql
  principal_tests.sql
  public_tests.sql
  ai_tests.sql
  ai_copilot_tests.sql
  lifecycle_tests.sql
  rls_grants_tests.sql
  cost_tests.sql
  multi_branch_tests.sql
  hostel_tests.sql
  go_live_tests.sql
  import_bundle_tests.sql
  setup_readiness_tests.sql
  copilot_tests.sql
  owner_draw_tests.sql
  offline_platform_tests.sql
)
out=""
failed=0
for file in "${sql_tests[@]}"; do
  status=0
  result="$(psql -X -q -d "$db" -f "$here/tests/$file" 2>&1)" || status=$?
  out="$out"$'\n'"$result"
  if [ "$status" -ne 0 ]; then
    echo "FAIL $file: psql exited with status $status"
    failed=1
  elif printf '%s\n' "$result" | grep -E '(^|: )(ERROR|FATAL|PANIC):' >/dev/null; then
    echo "FAIL $file: psql reported an error"
    printf '%s\n' "$result" | grep -E '(^|: )(ERROR|FATAL|PANIC):' | sed -E 's/^psql:[^ ]+ //' | head -20
    failed=1
  fi
done
echo "$out" | grep -E "PASS|FAIL" | sed -E 's/^psql:[^ ]+ NOTICE:  //' || true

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

if [ "$failed" -ne 0 ] || grep -q "FAIL" <<< "$out"; then
  echo "RESULT: FAILED"
  exit 1
fi
echo "RESULT: ALL PASSED ($(grep -c PASS <<< "$out") postgres checks)"
