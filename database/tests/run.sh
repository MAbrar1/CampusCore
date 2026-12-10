#!/usr/bin/env bash
# Applies every migration to a throw-away PostgreSQL database and runs the assertions.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres database/tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"; db="cc_test_$$"
psql -qc "CREATE DATABASE $db"; trap 'psql -qc "DROP DATABASE IF EXISTS $db" >/dev/null' EXIT
for f in platform/001_platform_core.sql tenant/001_tenant_core.sql tenant/002_cashier_and_private_vault.sql; do
  psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/$f" >/dev/null 2>&1 || { echo "FAIL migration $f"; exit 1; }
done
echo "PASS migrations apply cleanly"
out="$(psql -q -d "$db" -f "$here/tests/tenant_platform_tests.sql" 2>&1)"
out2="$(psql -q -d "$db" -f "$here/tests/cashier_vault_tests.sql" 2>&1)"; out="$out"$'\n'"$out2"
echo "$out" | grep -E "PASS|FAIL" | sed -E 's/^psql:[^ ]+ NOTICE:  //'
python3 "$here/tests/local_tests.py"
if echo "$out" | grep -q "FAIL"; then echo "RESULT: FAILED"; exit 1; fi
echo "RESULT: ALL PASSED ($(echo "$out" | grep -c PASS) postgres checks)"
