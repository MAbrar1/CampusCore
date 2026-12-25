-- Lifecycle RLS, grant and version checks (FAM-18, migration 042).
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
 ('00000000-0000-0000-0000-00000000fc01','00000000-0000-0000-0000-00000000cb18','L1','Life Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fc02','00000000-0000-0000-0000-00000000cb18','L2','Life North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fc03','00000000-0000-0000-0000-00000000cb19','L1','Other Life School','Asia/Karachi','active');
INSERT INTO school.lifecycle_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000cb18','00000000-0000-0000-0000-00000000fc01','{"settings":{"graceDays":14,"undoDays":7},"people":[],"operations":{}}',1,'registrar-1'),
 ('00000000-0000-0000-0000-00000000cb18','00000000-0000-0000-0000-00000000fc02','{}',1,'registrar-1'),
 ('00000000-0000-0000-0000-00000000cb19','00000000-0000-0000-0000-00000000fc03','{}',1,'registrar-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('lifecycle no tenant context returns 0 state rows', (SELECT count(*) FROM school.lifecycle_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000cb18',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000fc01',false);
SELECT pg_temp.expect_eq('lifecycle branch user sees own branch state only', (SELECT count(*) FROM school.lifecycle_state), 1);
SELECT pg_temp.expect_eq('lifecycle cross-branch row hidden', (SELECT count(*) FROM school.lifecycle_state WHERE branch_id='00000000-0000-0000-0000-00000000fc02'), 0);
SELECT pg_temp.expect_eq('lifecycle cross-tenant row hidden', (SELECT count(*) FROM school.lifecycle_state WHERE tenant_id='00000000-0000-0000-0000-00000000cb19'), 0);

SELECT pg_temp.expect_fail('lifecycle forged tenant insert rejected', $$INSERT INTO school.lifecycle_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000cb19','00000000-0000-0000-0000-00000000fc03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('lifecycle other-branch insert rejected', $$INSERT INTO school.lifecycle_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000cb18','00000000-0000-0000-0000-00000000fc02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('lifecycle duplicate branch row rejected', $$INSERT INTO school.lifecycle_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000cb18','00000000-0000-0000-0000-00000000fc01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('lifecycle zero version rejected', $$INSERT INTO school.lifecycle_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000cb18','00000000-0000-0000-0000-00000000fc01','{}',0,'x')$$);

UPDATE school.lifecycle_state SET state='{"settings":{"graceDays":21,"undoDays":7},"people":[],"operations":{}}'::jsonb, version=version+1, updated_by='registrar-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000cb18' AND branch_id='00000000-0000-0000-0000-00000000fc01';
SELECT pg_temp.expect_eq('lifecycle runtime updates own row', (SELECT count(*) FROM school.lifecycle_state WHERE version=2 AND updated_by='registrar-2'), 1);
UPDATE school.lifecycle_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000fc02';
SELECT pg_temp.expect_eq('lifecycle runtime sees its updated row only', (SELECT count(*) FROM school.lifecycle_state), 1);
SELECT pg_temp.expect_fail('lifecycle runtime delete denied', $$DELETE FROM school.lifecycle_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('lifecycle tenant admin sees both tenant branches', (SELECT count(*) FROM school.lifecycle_state), 2);
SELECT pg_temp.expect_eq('lifecycle tenant admin cannot see other tenant', (SELECT count(*) FROM school.lifecycle_state WHERE tenant_id='00000000-0000-0000-0000-00000000cb19'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('lifecycle own update persisted grace days', (SELECT count(*) FROM school.lifecycle_state WHERE tenant_id='00000000-0000-0000-0000-00000000cb18' AND branch_id='00000000-0000-0000-0000-00000000fc01' AND version=2 AND state->'settings'->>'graceDays'='21'), 1);
SELECT pg_temp.expect_eq('lifecycle other branch row unchanged', (SELECT count(*) FROM school.lifecycle_state WHERE tenant_id='00000000-0000-0000-0000-00000000cb18' AND branch_id='00000000-0000-0000-0000-00000000fc02' AND version=1 AND updated_by='registrar-1'), 1);
SELECT pg_temp.expect_fail('lifecycle owner zero version rejected', $$UPDATE school.lifecycle_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000fc01'$$);
SELECT pg_temp.expect_fail('lifecycle owner negative version rejected', $$UPDATE school.lifecycle_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000fc01'$$);
