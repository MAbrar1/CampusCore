-- Stores RLS, grant and version checks (FAM-11, migration 034).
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
 ('00000000-0000-0000-0000-00000000d901','00000000-0000-0000-0000-00000000b911','S1','Stores Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000d902','00000000-0000-0000-0000-00000000b911','S2','Stores North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000d903','00000000-0000-0000-0000-00000000b912','S1','Other Stores School','Asia/Karachi','active');
INSERT INTO school.stores_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000b911','00000000-0000-0000-0000-00000000d901','{"items":[],"operations":{}}',1,'stores-1'),
 ('00000000-0000-0000-0000-00000000b911','00000000-0000-0000-0000-00000000d902','{}',1,'stores-1'),
 ('00000000-0000-0000-0000-00000000b912','00000000-0000-0000-0000-00000000d903','{}',1,'stores-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('stores no tenant context returns 0 state rows', (SELECT count(*) FROM school.stores_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000b911',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000d901',false);
SELECT pg_temp.expect_eq('stores branch user sees own branch state only', (SELECT count(*) FROM school.stores_state), 1);
SELECT pg_temp.expect_eq('stores branch user reads own row', (SELECT count(*) FROM school.stores_state WHERE branch_id='00000000-0000-0000-0000-00000000d901'), 1);
SELECT pg_temp.expect_eq('stores cross-branch row hidden', (SELECT count(*) FROM school.stores_state WHERE branch_id='00000000-0000-0000-0000-00000000d902'), 0);
SELECT pg_temp.expect_eq('stores cross-tenant row hidden', (SELECT count(*) FROM school.stores_state WHERE tenant_id='00000000-0000-0000-0000-00000000b912'), 0);

SELECT pg_temp.expect_fail('stores forged tenant insert rejected', $$INSERT INTO school.stores_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000b912','00000000-0000-0000-0000-00000000d903','{}',1,'x')$$);
SELECT pg_temp.expect_fail('stores other-branch insert rejected', $$INSERT INTO school.stores_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000b911','00000000-0000-0000-0000-00000000d902','{}',1,'x')$$);
SELECT pg_temp.expect_fail('stores duplicate branch row rejected', $$INSERT INTO school.stores_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000b911','00000000-0000-0000-0000-00000000d901','{}',1,'x')$$);
SELECT pg_temp.expect_fail('stores zero version rejected', $$INSERT INTO school.stores_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000b911','00000000-0000-0000-0000-00000000d901','{}',0,'x')$$);

UPDATE school.stores_state SET state='{"items":[{"id":"i1"}],"operations":{}}'::jsonb, version=version+1, updated_by='stores-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000b911' AND branch_id='00000000-0000-0000-0000-00000000d901';
SELECT pg_temp.expect_eq('stores runtime updates own row', (SELECT count(*) FROM school.stores_state WHERE version=2 AND updated_by='stores-2'), 1);
UPDATE school.stores_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000d902';
SELECT pg_temp.expect_eq('stores runtime sees its updated row only', (SELECT count(*) FROM school.stores_state), 1);
SELECT pg_temp.expect_fail('stores runtime delete denied', $$DELETE FROM school.stores_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('stores tenant admin sees both tenant branches', (SELECT count(*) FROM school.stores_state), 2);
SELECT pg_temp.expect_eq('stores tenant admin cannot see other tenant', (SELECT count(*) FROM school.stores_state WHERE tenant_id='00000000-0000-0000-0000-00000000b912'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('stores own update persisted state and version', (SELECT count(*) FROM school.stores_state WHERE tenant_id='00000000-0000-0000-0000-00000000b911' AND branch_id='00000000-0000-0000-0000-00000000d901' AND version=2 AND updated_by='stores-2' AND state->'items'->0->>'id'='i1'), 1);
SELECT pg_temp.expect_eq('stores other branch row unchanged', (SELECT count(*) FROM school.stores_state WHERE tenant_id='00000000-0000-0000-0000-00000000b911' AND branch_id='00000000-0000-0000-0000-00000000d902' AND version=1 AND updated_by='stores-1'), 1);
SELECT pg_temp.expect_fail('stores owner zero version rejected', $$UPDATE school.stores_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000d901'$$);
SELECT pg_temp.expect_fail('stores owner negative version rejected', $$UPDATE school.stores_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000d901'$$);
