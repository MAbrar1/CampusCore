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

out="$(psql -X -q -d "$db" -f "$here/tests/tenant_platform_tests.sql" 2>&1)"
out2="$(psql -X -q -d "$db" -f "$here/tests/cashier_vault_tests.sql" 2>&1)"; out="$out"$'\n'"$out2"
out3="$(psql -X -q -d "$db" -f "$here/tests/sync_inbox_tests.sql" 2>&1)"; out="$out"$'\n'"$out3"
out4="$(psql -X -q -d "$db" -f "$here/tests/closed_day_tests.sql" 2>&1)"; out="$out"$'\n'"$out4"
out5="$(psql -X -q -d "$db" -f "$here/tests/admissions_tests.sql" 2>&1)"; out="$out"$'\n'"$out5"
out6="$(psql -X -q -d "$db" -f "$here/tests/payroll_tests.sql" 2>&1)"; out="$out"$'\n'"$out6"
out7="$(psql -X -q -d "$db" -f "$here/tests/transport_tests.sql" 2>&1)"; out="$out"$'\n'"$out7"
out8="$(psql -X -q -d "$db" -f "$here/tests/stores_tests.sql" 2>&1)"; out="$out"$'\n'"$out8"

out9="$(psql -X -q -d "$db" -f "$here/tests/library_tests.sql" 2>&1)"; out="$out"$'
'"$out9"
out10="$(psql -X -q -d "$db" -f "$here/tests/safety_tests.sql" 2>&1)"; out="$out"$'
'"$out10"
out11="$(psql -X -q -d "$db" -f "$here/tests/consent_tests.sql" 2>&1)"; out="$out"$'
'"$out11"
out12="$(psql -X -q -d "$db" -f "$here/tests/principal_tests.sql" 2>&1)"; out="$out"$'\n'"$out12"
out13="$(psql -X -q -d "$db" -f "$here/tests/public_tests.sql" 2>&1)"; out="$out"$'\n'"$out13"
out14="$(psql -X -q -d "$db" -f "$here/tests/ai_tests.sql" 2>&1)"; out="$out"$'\n'"$out14"
out15="$(psql -X -q -d "$db" -f "$here/tests/lifecycle_tests.sql" 2>&1)"; out="$out"$'\n'"$out15"
out16="$(psql -X -q -d "$db" -f "$here/tests/rls_grants_tests.sql" 2>&1)"; out="$out"$'\n'"$out16"
out17="$(psql -X -q -d "$db" -f "$here/tests/cost_tests.sql" 2>&1)"; out="$out"$'\n'"$out17"
out18="$(psql -X -q -d "$db" -f "$here/tests/multi_branch_tests.sql" 2>&1)"; out="$out"$'\n'"$out18"
out19="$(psql -X -q -d "$db" -f "$here/tests/hostel_tests.sql" 2>&1)"; out="$out"$'\n'"$out19"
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

if echo "$out" | grep -q "FAIL"; then echo "RESULT: FAILED"; exit 1; fi
echo "RESULT: ALL PASSED ($(echo "$out" | grep -c PASS) postgres checks)"
