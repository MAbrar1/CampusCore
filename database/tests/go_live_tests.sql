-- Go-live RLS, grant and version checks (FAM-22, migration 046).
-- Executed by tests/run.sh as superuser after all migrations. Prints PASS/FAIL.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO school.branches(id,tenant_id,branch_code,branch_name,timezone_id,status) VALUES
 ('00000000-0000-0000-0000-00000000fb01','00000000-0000-0000-0000-00000000db12','G1','Go-live Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fb02','00000000-0000-0000-0000-00000000db12','G2','Go-live North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fb03','00000000-0000-0000-0000-00000000db13','G1','Other Go-live School','Asia/Karachi','active');
INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000db12','00000000-0000-0000-0000-00000000fb01','{"gates":{"data":{"status":"green"}}}',1,'lead-1'),
 ('00000000-0000-0000-0000-00000000db12','00000000-0000-0000-0000-00000000fb02','{}',1,'lead-1'),
 ('00000000-0000-0000-0000-00000000db13','00000000-0000-0000-0000-00000000fb03','{}',1,'lead-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('go-live no tenant context returns 0 rows', (SELECT count(*) FROM school.go_live_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000db12',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000fb01',false);
SELECT pg_temp.expect_eq('go-live branch user sees own branch state only', (SELECT count(*) FROM school.go_live_state), 1);
SELECT pg_temp.expect_eq('go-live cross-branch row hidden', (SELECT count(*) FROM school.go_live_state WHERE branch_id='00000000-0000-0000-0000-00000000fb02'), 0);
SELECT pg_temp.expect_eq('go-live cross-tenant row hidden', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000db13'), 0);

SELECT pg_temp.expect_fail('go-live forged tenant insert rejected', $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000db13','00000000-0000-0000-0000-00000000fb03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('go-live other-branch insert rejected', $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000db12','00000000-0000-0000-0000-00000000fb02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('go-live duplicate branch row rejected', $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000db12','00000000-0000-0000-0000-00000000fb01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('go-live zero version rejected', $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000db12','00000000-0000-0000-0000-00000000fb01','{}',0,'x')$$);

UPDATE school.go_live_state SET state='{"gates":{"data":{"status":"waived"}}}'::jsonb, version=version+1, updated_by='lead-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000db12' AND branch_id='00000000-0000-0000-0000-00000000fb01';
SELECT pg_temp.expect_eq('go-live runtime updates own row with matching version', (SELECT count(*) FROM school.go_live_state WHERE version=2 AND updated_by='lead-2'), 1);
UPDATE school.go_live_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000fb02';
SELECT pg_temp.expect_eq('go-live runtime sees its updated row only', (SELECT count(*) FROM school.go_live_state), 1);
SELECT pg_temp.expect_fail('go-live runtime delete denied', $$DELETE FROM school.go_live_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('go-live tenant admin sees both tenant branches', (SELECT count(*) FROM school.go_live_state), 2);
SELECT pg_temp.expect_eq('go-live tenant admin cannot see other tenant', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000db13'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('go-live own update persisted state and version', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000db12' AND branch_id='00000000-0000-0000-0000-00000000fb01' AND version=2 AND updated_by='lead-2' AND state->'gates'->'data'->>'status'='waived'), 1);
SELECT pg_temp.expect_eq('go-live other branch row unchanged', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000db12' AND branch_id='00000000-0000-0000-0000-00000000fb02' AND version=1 AND updated_by='lead-1'), 1);
SELECT pg_temp.expect_fail('go-live owner zero version rejected', $$UPDATE school.go_live_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000fb01'$$);
SELECT pg_temp.expect_fail('go-live owner negative version rejected', $$UPDATE school.go_live_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000fb01'$$);
