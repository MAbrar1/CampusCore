-- Principal dashboard RLS, grant and version checks (FAM-15, migration 038).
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
 ('00000000-0000-0000-0000-00000000fd01','00000000-0000-0000-0000-00000000c918','D1','Dashboard Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fd02','00000000-0000-0000-0000-00000000c918','D2','Dashboard North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fd03','00000000-0000-0000-0000-00000000c919','D1','Other Dashboard School','Asia/Karachi','active');
INSERT INTO school.principal_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000c918','00000000-0000-0000-0000-00000000fd01','{"metrics":[{"id":"m1","key":"attendance_rate","value":94}],"operations":{}}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000c918','00000000-0000-0000-0000-00000000fd02','{}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000c919','00000000-0000-0000-0000-00000000fd03','{}',1,'principal-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('principal no tenant context returns 0 state rows', (SELECT count(*) FROM school.principal_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000c918',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000fd01',false);
SELECT pg_temp.expect_eq('principal branch user sees own branch state only', (SELECT count(*) FROM school.principal_state), 1);
SELECT pg_temp.expect_eq('principal cross-branch row hidden', (SELECT count(*) FROM school.principal_state WHERE branch_id='00000000-0000-0000-0000-00000000fd02'), 0);
SELECT pg_temp.expect_eq('principal cross-tenant row hidden', (SELECT count(*) FROM school.principal_state WHERE tenant_id='00000000-0000-0000-0000-00000000c919'), 0);

SELECT pg_temp.expect_fail('principal forged tenant insert rejected', $$INSERT INTO school.principal_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c919','00000000-0000-0000-0000-00000000fd03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('principal other-branch insert rejected', $$INSERT INTO school.principal_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c918','00000000-0000-0000-0000-00000000fd02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('principal duplicate branch row rejected', $$INSERT INTO school.principal_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c918','00000000-0000-0000-0000-00000000fd01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('principal zero version rejected', $$INSERT INTO school.principal_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c918','00000000-0000-0000-0000-00000000fd01','{}',0,'x')$$);

UPDATE school.principal_state SET state='{"metrics":[{"id":"m1","key":"attendance_rate","value":94},{"id":"m2","key":"collection_rate","value":80}],"operations":{}}'::jsonb, version=version+1, updated_by='principal-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000c918' AND branch_id='00000000-0000-0000-0000-00000000fd01';
SELECT pg_temp.expect_eq('principal runtime updates own row', (SELECT count(*) FROM school.principal_state WHERE version=2 AND updated_by='principal-2'), 1);
UPDATE school.principal_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000fd02';
SELECT pg_temp.expect_eq('principal runtime sees its updated row only', (SELECT count(*) FROM school.principal_state), 1);
SELECT pg_temp.expect_fail('principal runtime delete denied', $$DELETE FROM school.principal_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('principal tenant admin sees both tenant branches', (SELECT count(*) FROM school.principal_state), 2);
SELECT pg_temp.expect_eq('principal tenant admin cannot see other tenant', (SELECT count(*) FROM school.principal_state WHERE tenant_id='00000000-0000-0000-0000-00000000c919'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('principal own update persisted snapshots', (SELECT count(*) FROM school.principal_state WHERE tenant_id='00000000-0000-0000-0000-00000000c918' AND branch_id='00000000-0000-0000-0000-00000000fd01' AND version=2 AND state->'metrics'->1->>'key'='collection_rate'), 1);
SELECT pg_temp.expect_eq('principal other branch row unchanged', (SELECT count(*) FROM school.principal_state WHERE tenant_id='00000000-0000-0000-0000-00000000c918' AND branch_id='00000000-0000-0000-0000-00000000fd02' AND version=1 AND updated_by='principal-1'), 1);
SELECT pg_temp.expect_fail('principal owner zero version rejected', $$UPDATE school.principal_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000fd01'$$);
SELECT pg_temp.expect_fail('principal owner negative version rejected', $$UPDATE school.principal_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000fd01'$$);
