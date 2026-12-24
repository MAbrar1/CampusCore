#!/usr/bin/env bash
# CampusCore migration runner (DAT-01).
#
#   database/platform/migrate.sh <database> [migration-dir ...]
#
# Applies every *.sql file in the given directories in lexical order and records the
# SHA-256 of each file in public.cc_schema_migrations. Behaviour:
#
#   * empty database   -> every migration applies
#   * already migrated -> every migration is skipped (idempotent second run)
#   * changed file     -> aborts with exit 2 and applies nothing further
#
# A changed migration file is never re-applied: history is immutable, so the fix is a new
# migration plus a documented rollback (see MIGRATIONS.md).
#
# Connection comes from the standard libpq environment variables (PGHOST, PGPORT,
# PGUSER, PGPASSWORD, PGSSLMODE) so no credential is ever written to a file.
set -euo pipefail

db="${1:-}"
if [ -z "$db" ]; then
  echo "usage: $0 <database> [migration-dir ...]" >&2
  exit 64
fi
shift

here="$(cd "$(dirname "$0")" && pwd)"
dirs=("$@")
if [ ${#dirs[@]} -eq 0 ]; then
  dirs=("$here" "$here/../tenant")
fi

psql_run() { psql -X -q -v ON_ERROR_STOP=1 -d "$db" "$@"; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    echo "no SHA-256 tool available (sha256sum or shasum)" >&2
    exit 69
  fi
}

psql_run -c "CREATE TABLE IF NOT EXISTS public.cc_schema_migrations (
  filename    text PRIMARY KEY,
  checksum    text NOT NULL,
  applied_at  timestamptz NOT NULL DEFAULT now()
)" >/dev/null

applied=0
skipped=0

for dir in "${dirs[@]}"; do
  [ -d "$dir" ] || { echo "not a directory: $dir" >&2; exit 66; }
  group="$(basename "$(cd "$dir" && pwd)")"
  for file in "$dir"/*.sql; do
    [ -e "$file" ] || continue
    name="$group/$(basename "$file")"
    checksum="$(sha256_of "$file")"
    recorded="$(psql_run -tAc "SELECT checksum FROM public.cc_schema_migrations WHERE filename = '$name'")"

    if [ -n "$recorded" ]; then
      if [ "$recorded" != "$checksum" ]; then
        echo "CHECKSUM MISMATCH: $name" >&2
        echo "  recorded $recorded" >&2
        echo "  on disk  $checksum" >&2
        echo "A migration that already ran must never change. Add a new migration and" >&2
        echo "document the rollback in database/platform/MIGRATIONS.md." >&2
        exit 2
      fi
      echo "skip  $name (already applied)"
      skipped=$((skipped + 1))
      continue
    fi

    echo "apply $name"
    # The migration files manage their own transaction, so they are executed verbatim.
    psql_run -f "$file" >/dev/null
    psql_run -c "INSERT INTO public.cc_schema_migrations(filename, checksum) VALUES ('$name', '$checksum')" >/dev/null
    applied=$((applied + 1))
  done
done

echo "migrations: $applied applied, $skipped already present"
