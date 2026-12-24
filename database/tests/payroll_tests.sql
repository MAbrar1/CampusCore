-- Payroll core RLS, grant, version and state checks (FAM-09, migration 032).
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
 ('00000000-0000-0000-0000-00000000b901','00000000-0000-0000-0000-00000000a901','P1','Payroll Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000b902','00000000-0000-0000-0000-00000000a901','P2','Payroll North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000b903','00000000-0000-0000-0000-00000000a902','P1','Other Payroll School','Asia/Karachi','active');
INSERT INTO school.payroll_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000a901','00000000-0000-0000-0000-00000000b901','{"runs":[],"operations":{}}',1,'hr-1'),
 ('00000000-0000-0000-0000-00000000a901','00000000-0000-0000-0000-00000000b902','{}',1,'hr-1'),
 ('00000000-0000-0000-0000-00000000a902','00000000-0000-0000-0000-00000000b903','{}',1,'hr-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('payroll no tenant context returns 0 state rows', (SELECT count(*) FROM school.payroll_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000a901',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000b901',false);
SELECT pg_temp.expect_eq('payroll branch user sees own branch state only', (SELECT count(*) FROM school.payroll_state), 1);
SELECT pg_temp.expect_eq('payroll branch user reads own row', (SELECT count(*) FROM school.payroll_state WHERE branch_id='00000000-0000-0000-0000-00000000b901'), 1);
SELECT pg_temp.expect_eq('payroll cross-branch row hidden', (SELECT count(*) FROM school.payroll_state WHERE branch_id='00000000-0000-0000-0000-00000000b902'), 0);
SELECT pg_temp.expect_eq('payroll cross-tenant row hidden', (SELECT count(*) FROM school.payroll_state WHERE tenant_id='00000000-0000-0000-0000-00000000a902'), 0);

SELECT pg_temp.expect_fail('payroll forged tenant insert rejected', $$INSERT INTO school.payroll_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a902','00000000-0000-0000-0000-00000000b903','{}',1,'x')$$);
SELECT pg_temp.expect_fail('payroll other-branch insert rejected', $$INSERT INTO school.payroll_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a901','00000000-0000-0000-0000-00000000b902','{}',1,'x')$$);
SELECT pg_temp.expect_fail('payroll duplicate branch row rejected', $$INSERT INTO school.payroll_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a901','00000000-0000-0000-0000-00000000b901','{}',1,'x')$$);
SELECT pg_temp.expect_fail('payroll zero version rejected', $$INSERT INTO school.payroll_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a901','00000000-0000-0000-0000-00000000b901','{}',0,'x')$$);

UPDATE school.payroll_state SET state='{"runs":[{"id":"r1"}],"operations":{}}'::jsonb, version=version+1, updated_by='hr-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000a901' AND branch_id='00000000-0000-0000-0000-00000000b901';
SELECT pg_temp.expect_eq('payroll runtime updates own row', (SELECT count(*) FROM school.payroll_state WHERE version=2 AND updated_by='hr-2'), 1);
UPDATE school.payroll_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000b902';
SELECT pg_temp.expect_eq('payroll runtime sees its updated row only', (SELECT count(*) FROM school.payroll_state), 1);
SELECT pg_temp.expect_fail('payroll runtime delete denied', $$DELETE FROM school.payroll_state$$);
SELECT pg_temp.expect_fail('payroll runtime duplicate update denied', $$INSERT INTO school.payroll_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a901','00000000-0000-0000-0000-00000000b901','{}',1,'x')$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('payroll tenant admin sees both tenant branches', (SELECT count(*) FROM school.payroll_state), 2);
SELECT pg_temp.expect_eq('payroll tenant admin cannot see other tenant', (SELECT count(*) FROM school.payroll_state WHERE tenant_id='00000000-0000-0000-0000-00000000a902'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('payroll own update persisted state and version', (SELECT count(*) FROM school.payroll_state WHERE tenant_id='00000000-0000-0000-0000-00000000a901' AND branch_id='00000000-0000-0000-0000-00000000b901' AND version=2 AND updated_by='hr-2' AND state->'runs'->0->>'id'='r1'), 1);
SELECT pg_temp.expect_eq('payroll other branch row unchanged', (SELECT count(*) FROM school.payroll_state WHERE tenant_id='00000000-0000-0000-0000-00000000a901' AND branch_id='00000000-0000-0000-0000-00000000b902' AND version=1 AND updated_by='hr-1'), 1);
SELECT pg_temp.expect_fail('payroll owner zero version rejected', $$UPDATE school.payroll_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000b901'$$);
SELECT pg_temp.expect_fail('payroll owner negative version rejected', $$UPDATE school.payroll_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000b901'$$);
