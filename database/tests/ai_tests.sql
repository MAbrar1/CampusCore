-- AI gateway safeguards RLS, grant and version checks (FAM-17, migration 040).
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
 ('00000000-0000-0000-0000-00000000ff01','00000000-0000-0000-0000-00000000ca20','A1','AI Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000ff02','00000000-0000-0000-0000-00000000ca20','A2','AI North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000ff03','00000000-0000-0000-0000-00000000ca21','A1','Other AI School','Asia/Karachi','active');
INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','{"settings":{"killSwitch":false,"monthlyCapMinor":1000,"userMonthlyCapMinor":0,"redactionRules":["Sample Student"]},"operations":{}}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','{}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','{}',1,'principal-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('ai no tenant context returns 0 state rows', (SELECT count(*) FROM school.ai_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000ca20',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000ff01',false);
SELECT pg_temp.expect_eq('ai branch user sees own branch state only', (SELECT count(*) FROM school.ai_state), 1);
SELECT pg_temp.expect_eq('ai cross-branch row hidden', (SELECT count(*) FROM school.ai_state WHERE branch_id='00000000-0000-0000-0000-00000000ff02'), 0);
SELECT pg_temp.expect_eq('ai cross-tenant row hidden', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca21'), 0);

SELECT pg_temp.expect_fail('ai forged tenant insert rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('ai other-branch insert rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('ai duplicate branch row rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('ai zero version rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','{}',0,'x')$$);

UPDATE school.ai_state SET state='{"settings":{"killSwitch":true,"monthlyCapMinor":1000,"userMonthlyCapMinor":0,"redactionRules":[]},"operations":{}}'::jsonb, version=version+1, updated_by='principal-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff01';
SELECT pg_temp.expect_eq('ai runtime updates own row', (SELECT count(*) FROM school.ai_state WHERE version=2 AND updated_by='principal-2'), 1);
UPDATE school.ai_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000ff02';
SELECT pg_temp.expect_eq('ai runtime sees its updated row only', (SELECT count(*) FROM school.ai_state), 1);
SELECT pg_temp.expect_fail('ai runtime delete denied', $$DELETE FROM school.ai_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('ai tenant admin sees both tenant branches', (SELECT count(*) FROM school.ai_state), 2);
SELECT pg_temp.expect_eq('ai tenant admin cannot see other tenant', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca21'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('ai own update persisted kill switch', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff01' AND version=2 AND state->'settings'->>'killSwitch'='true'), 1);
SELECT pg_temp.expect_eq('ai other branch row unchanged', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff02' AND version=1 AND updated_by='principal-1'), 1);
SELECT pg_temp.expect_fail('ai owner zero version rejected', $$UPDATE school.ai_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000ff01'$$);
SELECT pg_temp.expect_fail('ai owner negative version rejected', $$UPDATE school.ai_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000ff01'$$);
