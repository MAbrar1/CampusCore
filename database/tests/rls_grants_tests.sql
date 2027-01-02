-- DAT guard: every tenant table must enable and force row-level security, and the
-- runtime role must have the exact table grants the migrations intend.
--
-- Scope is the tenant schemas `school` and `private_vault`. The two pre-tenant
-- lookup tables in migration 018 (parent_activation_codes and parent_sessions)
-- are the only documented RLS exception: activation happens before a tenant is
-- known and the rows hold only hashes looked up by exact hash. They still must
-- keep their exact runtime grants.
--
-- The default runtime grant is SELECT, INSERT, UPDATE (the migration 042 pattern).
-- Append-only and lookup tables must use their listed projection; any new table
-- that grants DELETE, TRUNCATE or an unexpected combination fails this check.

CREATE OR REPLACE FUNCTION pg_temp.expect_zero(name text, n bigint) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF n = 0 THEN
    RAISE NOTICE 'PASS %', name;
  ELSE
    RAISE NOTICE 'FAIL % (found %)', name, n;
  END IF;
END $$;

DO $$
DECLARE
  n bigint;
BEGIN
  SELECT count(*) INTO n
  FROM pg_class c
  JOIN pg_namespace ns ON ns.oid = c.relnamespace
  WHERE ns.nspname IN ('school', 'private_vault') AND c.relkind IN ('r', 'p');
  IF n >= 80 THEN
    RAISE NOTICE 'PASS tenant tables present (%)', n;
  ELSE
    RAISE NOTICE 'FAIL tenant tables present (%)', n;
  END IF;
END $$;

-- Every tenant table must have RLS enabled and forced, except the two pre-tenant
-- lookup tables documented in migration 018.
SELECT pg_temp.expect_zero(
  'tenant tables enable and force RLS',
  (
    SELECT count(*)
    FROM pg_class c
    JOIN pg_namespace ns ON ns.oid = c.relnamespace
    WHERE ns.nspname IN ('school', 'private_vault')
      AND c.relkind IN ('r', 'p')
      AND (NOT c.relrowsecurity OR NOT c.relforcerowsecurity)
      AND NOT (ns.nspname = 'school' AND c.relname IN ('parent_activation_codes', 'parent_sessions'))
  )
);

-- Exact runtime table grants. Default tenant table: SELECT, INSERT, UPDATE.
-- Exceptions: private_vault tables also allow DELETE; school.students allows
-- DELETE only under the restrictive import-undo policy (migration 047);
-- append-only and lookup tables allow only the privileges listed below.
DO $$
DECLARE
  mismatches bigint;
  mismatch text;
BEGIN
  WITH tables AS (
    SELECT ns.nspname AS table_schema, c.relname AS table_name, c.oid
    FROM pg_class c
    JOIN pg_namespace ns ON ns.oid = c.relnamespace
    WHERE ns.nspname IN ('school', 'private_vault')
      AND c.relkind IN ('r', 'p')
  ),
  expected AS (
    SELECT
      t.table_schema,
      t.table_name,
      t.oid,
      CASE
        WHEN t.table_schema = 'private_vault' THEN 'DELETE,INSERT,SELECT,UPDATE'
        WHEN t.table_schema = 'school' AND t.table_name = 'students' THEN 'DELETE,INSERT,SELECT,UPDATE'
        WHEN t.table_name = 'parent_activation_codes' THEN 'SELECT,UPDATE'
        WHEN t.table_name IN (
          'admission_families', 'admission_scores', 'admission_stage_events',
          'ai_audit', 'ai_messages', 'ai_operations', 'ai_usage', 'attendance_events',
          'brand_activations', 'brand_versions', 'cash_expense_decisions',
          'copilot_action_events', 'copilot_audit', 'copilot_messages', 'copilot_operations',
          'cash_expense_photos', 'cash_expenses', 'cash_handover_receipts',
          'cash_handovers', 'consent_records', 'defaulter_promise_events',
          'defaulter_stage_events', 'fee_ledger_entries',
          'fee_voucher_lines', 'gate_collector_approvals', 'gate_events',
          'gate_pickups', 'gate_scans', 'import_undo_bundle_students',
          'journal_lines', 'journals',
          'mark_revisions', 'notice_dispatches', 'offline_ocr_confirmations',
          'offline_self_test_reports', 'owner_draw_operations', 'owner_draws',
          'parent_sessions', 'receipts', 'sync_inbox', 'tenant_audit_events'
        ) THEN 'INSERT,SELECT'
        ELSE 'INSERT,SELECT,UPDATE'
      END AS expected_privs
    FROM tables t
  ),
  actual AS (
    SELECT
      e.table_schema,
      e.table_name,
      e.expected_privs,
      array_to_string(
        ARRAY(
          SELECT p
          FROM unnest(ARRAY['DELETE', 'INSERT', 'REFERENCES', 'SELECT', 'TRIGGER', 'TRUNCATE', 'UPDATE']) AS p
          WHERE has_table_privilege('cc_api_runtime', e.oid, p)
          ORDER BY p
        ),
        ','
      ) AS actual_privs
    FROM expected e
  ),
  bad AS (
    SELECT * FROM actual WHERE actual_privs <> expected_privs
  )
  SELECT
    (SELECT count(*) FROM bad),
    (SELECT string_agg(
      format('%I.%I got [%s] expected [%s]', table_schema, table_name, actual_privs, expected_privs),
      '; '
    ) FROM bad)
  INTO mismatches, mismatch;

  IF mismatches = 0 THEN
    RAISE NOTICE 'PASS tenant tables have exact runtime grants';
  ELSE
    RAISE NOTICE 'FAIL tenant tables have exact runtime grants (%)', mismatches;
    RAISE NOTICE 'FAIL runtime grant details: %', mismatch;
  END IF;
END $$;

-- Schema grants: usage only for the tenant runtime role, never CREATE.
DO $$
BEGIN
  IF has_schema_privilege('cc_api_runtime', 'school', 'USAGE')
     AND NOT has_schema_privilege('cc_api_runtime', 'school', 'CREATE')
     AND has_schema_privilege('cc_api_runtime', 'private_vault', 'USAGE')
     AND NOT has_schema_privilege('cc_api_runtime', 'private_vault', 'CREATE') THEN
    RAISE NOTICE 'PASS runtime schema grants exact';
  ELSE
    RAISE NOTICE 'FAIL runtime schema grants exact';
  END IF;
END $$;

-- The runtime role must not log in or bypass RLS.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_roles
    WHERE rolname = 'cc_api_runtime' AND NOT rolcanlogin AND NOT rolbypassrls
  ) THEN
    RAISE NOTICE 'PASS runtime role cannot log in or bypass RLS';
  ELSE
    RAISE NOTICE 'FAIL runtime role cannot log in or bypass RLS';
  END IF;
END $$;
