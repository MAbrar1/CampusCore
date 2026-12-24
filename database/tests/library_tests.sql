-- Library and visitors RLS, grant and version checks (FAM-12, migration 035).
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
 ('00000000-0000-0000-0000-00000000e901','00000000-0000-0000-0000-00000000c912','L1','Library Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000e902','00000000-0000-0000-0000-00000000c912','L2','Library North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000e903','00000000-0000-0000-0000-00000000c913','L1','Other Library School','Asia/Karachi','active');
INSERT INTO school.library_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000c912','00000000-0000-0000-0000-00000000e901','{"books":[{"id":"b1"}],"operations":{}}',1,'lib-1'),
 ('00000000-0000-0000-0000-00000000c912','00000000-0000-0000-0000-00000000e902','{}',1,'lib-1'),
 ('00000000-0000-0000-0000-00000000c913','00000000-0000-0000-0000-00000000e903','{}',1,'lib-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('library no tenant context returns 0 state rows', (SELECT count(*) FROM school.library_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000c912',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000e901',false);
SELECT pg_temp.expect_eq('library branch user sees own branch state only', (SELECT count(*) FROM school.library_state), 1);
SELECT pg_temp.expect_eq('library branch user reads own row', (SELECT count(*) FROM school.library_state WHERE branch_id='00000000-0000-0000-0000-00000000e901'), 1);
SELECT pg_temp.expect_eq('library cross-branch row hidden', (SELECT count(*) FROM school.library_state WHERE branch_id='00000000-0000-0000-0000-00000000e902'), 0);
SELECT pg_temp.expect_eq('library cross-tenant row hidden', (SELECT count(*) FROM school.library_state WHERE tenant_id='00000000-0000-0000-0000-00000000c913'), 0);

SELECT pg_temp.expect_fail('library forged tenant insert rejected', $$INSERT INTO school.library_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c913','00000000-0000-0000-0000-00000000e903','{}',1,'x')$$);
SELECT pg_temp.expect_fail('library other-branch insert rejected', $$INSERT INTO school.library_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c912','00000000-0000-0000-0000-00000000e902','{}',1,'x')$$);
SELECT pg_temp.expect_fail('library duplicate branch row rejected', $$INSERT INTO school.library_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c912','00000000-0000-0000-0000-00000000e901','{}',1,'x')$$);
SELECT pg_temp.expect_fail('library zero version rejected', $$INSERT INTO school.library_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c912','00000000-0000-0000-0000-00000000e901','{}',0,'x')$$);

UPDATE school.library_state SET state='{"books":[{"id":"b1"},{"id":"b2"}],"operations":{}}'::jsonb, version=version+1, updated_by='lib-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000c912' AND branch_id='00000000-0000-0000-0000-00000000e901';
SELECT pg_temp.expect_eq('library runtime updates own row', (SELECT count(*) FROM school.library_state WHERE version=2 AND updated_by='lib-2'), 1);
UPDATE school.library_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000e902';
SELECT pg_temp.expect_eq('library runtime sees its updated row only', (SELECT count(*) FROM school.library_state), 1);
SELECT pg_temp.expect_fail('library runtime delete denied', $$DELETE FROM school.library_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('library tenant admin sees both tenant branches', (SELECT count(*) FROM school.library_state), 2);
SELECT pg_temp.expect_eq('library tenant admin cannot see other tenant', (SELECT count(*) FROM school.library_state WHERE tenant_id='00000000-0000-0000-0000-00000000c913'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('library own update persisted state and version', (SELECT count(*) FROM school.library_state WHERE tenant_id='00000000-0000-0000-0000-00000000c912' AND branch_id='00000000-0000-0000-0000-00000000e901' AND version=2 AND updated_by='lib-2' AND state->'books'->1->>'id'='b2'), 1);
SELECT pg_temp.expect_eq('library other branch row unchanged', (SELECT count(*) FROM school.library_state WHERE tenant_id='00000000-0000-0000-0000-00000000c912' AND branch_id='00000000-0000-0000-0000-00000000e902' AND version=1 AND updated_by='lib-1'), 1);
SELECT pg_temp.expect_fail('library owner zero version rejected', $$UPDATE school.library_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000e901'$$);
SELECT pg_temp.expect_fail('library owner negative version rejected', $$UPDATE school.library_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000e901'$$);
