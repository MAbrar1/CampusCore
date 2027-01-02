-- Multi-branch RLS and version checks (FAM-20, migration 043).
-- Executed by tests/run.sh as superuser after all migrations. Prints PASS/FAIL.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO school.multi_branch_state(tenant_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000f0a1','{"settings":{"staleAfterHours":72,"undoHours":72},"transfers":[]}',1,'group-owner-1'),
 ('00000000-0000-0000-0000-00000000f0a2','{"settings":{"staleAfterHours":72,"undoHours":72},"transfers":[]}',1,'group-owner-1');

INSERT INTO platform.platform_users (id, subject_id, email_normalized, display_name, status, mfa_level)
VALUES ('00000000-0000-0000-0000-00000000f9a1','sql-owner','sql-owner@example.invalid','SQL Owner','active','mfa');
INSERT INTO platform.tenants (id, tenant_code, status, created_by_platform_user_id)
VALUES ('00000000-0000-0000-0000-00000000f0a1','mb-sql','active','00000000-0000-0000-0000-00000000f9a1');
INSERT INTO platform.tenant_entitlements (tenant_id, entitlement_key, value_json, source_type)
VALUES ('00000000-0000-0000-0000-00000000f0a1','branches','{"limit": 3}','plan');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('multi-branch no tenant context returns 0 rows', (SELECT count(*) FROM school.multi_branch_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000f0a1',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','',false);
SELECT pg_temp.expect_eq('multi-branch tenant context sees own group row only', (SELECT count(*) FROM school.multi_branch_state), 1);
SELECT pg_temp.expect_eq('multi-branch other tenant group row hidden', (SELECT count(*) FROM school.multi_branch_state WHERE tenant_id='00000000-0000-0000-0000-00000000f0a2'), 0);
SELECT pg_temp.expect_eq('multi-branch runtime reads own branch entitlement', (SELECT (school.tenant_branch_entitlement()->>'limit')::int), 3);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000f0a2',false);
SELECT pg_temp.expect_eq('multi-branch runtime cannot read another tenant branch entitlement', COALESCE((SELECT (school.tenant_branch_entitlement()->>'limit')::int), 0), 0);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000f0a1',false);

SELECT pg_temp.expect_fail('multi-branch forged tenant insert rejected', $$INSERT INTO school.multi_branch_state(tenant_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000f0a2','{}',1,'x')$$);
SELECT pg_temp.expect_fail('multi-branch duplicate tenant row rejected', $$INSERT INTO school.multi_branch_state(tenant_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000f0a1','{}',1,'x')$$);
SELECT pg_temp.expect_fail('multi-branch zero version rejected', $$INSERT INTO school.multi_branch_state(tenant_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000f0a1','{}',0,'x')$$);

UPDATE school.multi_branch_state SET state='{"settings":{"staleAfterHours":48,"undoHours":24},"transfers":[]}'::jsonb, version=version+1, updated_by='group-owner-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1';
SELECT pg_temp.expect_eq('multi-branch runtime updates own row with matching version', (SELECT count(*) FROM school.multi_branch_state WHERE version=2 AND updated_by='group-owner-2'), 1);
UPDATE school.multi_branch_state SET state='{"tampered":true}'::jsonb WHERE tenant_id='00000000-0000-0000-0000-00000000f0a2';
SELECT pg_temp.expect_eq('multi-branch other tenant update changed no row', (SELECT count(*) FROM school.multi_branch_state), 1);
SELECT pg_temp.expect_fail('multi-branch runtime delete denied', $$DELETE FROM school.multi_branch_state$$);
SELECT pg_temp.expect_fail('multi-branch runtime truncate denied', $$TRUNCATE school.multi_branch_state$$);

RESET ROLE;
SELECT pg_temp.expect_eq('multi-branch own update persisted', (SELECT count(*) FROM school.multi_branch_state WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1' AND version=2 AND state->'settings'->>'staleAfterHours'='48'), 1);
SELECT pg_temp.expect_eq('multi-branch other tenant row unchanged', (SELECT count(*) FROM school.multi_branch_state WHERE tenant_id='00000000-0000-0000-0000-00000000f0a2' AND version=1 AND updated_by='group-owner-1'), 1);
SELECT pg_temp.expect_fail('multi-branch owner zero version rejected', $$UPDATE school.multi_branch_state SET version=0 WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1'$$);
SELECT pg_temp.expect_fail('multi-branch owner negative version rejected', $$UPDATE school.multi_branch_state SET version=-1 WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1'$$);
SELECT pg_temp.expect_fail('multi-branch delegation matrix must be an array', $$UPDATE school.multi_branch_state SET state='{"delegationMatrix":{}}'::jsonb WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1'$$);
UPDATE school.multi_branch_state SET state=jsonb_set(state,'{delegationMatrix}','[{"area":"branding","mode":"admin_only","locked":false}]'::jsonb), version=version+1 WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1';
SELECT pg_temp.expect_eq('multi-branch delegation matrix array accepted', (SELECT count(*) FROM school.multi_branch_state WHERE tenant_id='00000000-0000-0000-0000-00000000f0a1' AND jsonb_array_length(state->'delegationMatrix')=1), 1);
