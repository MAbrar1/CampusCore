-- Public website RLS, grant and version checks (FAM-16, migration 039).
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
 ('00000000-0000-0000-0000-00000000fe01','00000000-0000-0000-0000-00000000ca18','W1','Web Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fe02','00000000-0000-0000-0000-00000000ca18','W2','Web North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fe03','00000000-0000-0000-0000-00000000ca19','W1','Other Web School','Asia/Karachi','active');
INSERT INTO school.public_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000ca18','00000000-0000-0000-0000-00000000fe01','{"site":{"nameEn":"Sample Public School","published":true,"cacheTtlSeconds":300},"operations":{}}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000ca18','00000000-0000-0000-0000-00000000fe02','{}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000ca19','00000000-0000-0000-0000-00000000fe03','{}',1,'principal-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('public no tenant context returns 0 state rows', (SELECT count(*) FROM school.public_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000ca18',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000fe01',false);
SELECT pg_temp.expect_eq('public branch user sees own branch state only', (SELECT count(*) FROM school.public_state), 1);
SELECT pg_temp.expect_eq('public cross-branch row hidden', (SELECT count(*) FROM school.public_state WHERE branch_id='00000000-0000-0000-0000-00000000fe02'), 0);
SELECT pg_temp.expect_eq('public cross-tenant row hidden', (SELECT count(*) FROM school.public_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca19'), 0);

SELECT pg_temp.expect_fail('public forged tenant insert rejected', $$INSERT INTO school.public_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca19','00000000-0000-0000-0000-00000000fe03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('public other-branch insert rejected', $$INSERT INTO school.public_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca18','00000000-0000-0000-0000-00000000fe02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('public duplicate branch row rejected', $$INSERT INTO school.public_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca18','00000000-0000-0000-0000-00000000fe01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('public zero version rejected', $$INSERT INTO school.public_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca18','00000000-0000-0000-0000-00000000fe01','{}',0,'x')$$);

UPDATE school.public_state SET state='{"site":{"nameEn":"Sample Public School","published":false,"cacheTtlSeconds":300},"operations":{}}'::jsonb, version=version+1, updated_by='principal-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000ca18' AND branch_id='00000000-0000-0000-0000-00000000fe01';
SELECT pg_temp.expect_eq('public runtime updates own row', (SELECT count(*) FROM school.public_state WHERE version=2 AND updated_by='principal-2'), 1);
UPDATE school.public_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000fe02';
SELECT pg_temp.expect_eq('public runtime sees its updated row only', (SELECT count(*) FROM school.public_state), 1);
SELECT pg_temp.expect_fail('public runtime delete denied', $$DELETE FROM school.public_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('public tenant admin sees both tenant branches', (SELECT count(*) FROM school.public_state), 2);
SELECT pg_temp.expect_eq('public tenant admin cannot see other tenant', (SELECT count(*) FROM school.public_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca19'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('public own update persisted unpublished site', (SELECT count(*) FROM school.public_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca18' AND branch_id='00000000-0000-0000-0000-00000000fe01' AND version=2 AND state->'site'->>'published'='false'), 1);
SELECT pg_temp.expect_eq('public other branch row unchanged', (SELECT count(*) FROM school.public_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca18' AND branch_id='00000000-0000-0000-0000-00000000fe02' AND version=1 AND updated_by='principal-1'), 1);
SELECT pg_temp.expect_fail('public owner zero version rejected', $$UPDATE school.public_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000fe01'$$);
SELECT pg_temp.expect_fail('public owner negative version rejected', $$UPDATE school.public_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000fe01'$$);
