-- Hostel RLS, grant and version checks (FAM-21, migration 044).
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
 ('00000000-0000-0000-0000-00000000f901','00000000-0000-0000-0000-00000000d912','H1','Hostel Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f902','00000000-0000-0000-0000-00000000d912','H2','Hostel North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f903','00000000-0000-0000-0000-00000000d913','H1','Other Hostel School','Asia/Karachi','active');
INSERT INTO school.hostel_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000d912','00000000-0000-0000-0000-00000000f901','{"rooms":[{"id":"r1"}]}',1,'warden-1'),
 ('00000000-0000-0000-0000-00000000d912','00000000-0000-0000-0000-00000000f902','{}',1,'warden-1'),
 ('00000000-0000-0000-0000-00000000d913','00000000-0000-0000-0000-00000000f903','{}',1,'warden-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('hostel no tenant context returns 0 rows', (SELECT count(*) FROM school.hostel_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d912',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000f901',false);
SELECT pg_temp.expect_eq('hostel branch user sees own branch state only', (SELECT count(*) FROM school.hostel_state), 1);
SELECT pg_temp.expect_eq('hostel branch user reads own row', (SELECT count(*) FROM school.hostel_state WHERE branch_id='00000000-0000-0000-0000-00000000f901'), 1);
SELECT pg_temp.expect_eq('hostel cross-branch row hidden', (SELECT count(*) FROM school.hostel_state WHERE branch_id='00000000-0000-0000-0000-00000000f902'), 0);
SELECT pg_temp.expect_eq('hostel cross-tenant row hidden', (SELECT count(*) FROM school.hostel_state WHERE tenant_id='00000000-0000-0000-0000-00000000d913'), 0);

SELECT pg_temp.expect_fail('hostel forged tenant insert rejected', $$INSERT INTO school.hostel_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d913','00000000-0000-0000-0000-00000000f903','{}',1,'x')$$);
SELECT pg_temp.expect_fail('hostel other-branch insert rejected', $$INSERT INTO school.hostel_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d912','00000000-0000-0000-0000-00000000f902','{}',1,'x')$$);
SELECT pg_temp.expect_fail('hostel duplicate branch row rejected', $$INSERT INTO school.hostel_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d912','00000000-0000-0000-0000-00000000f901','{}',1,'x')$$);
SELECT pg_temp.expect_fail('hostel zero version rejected', $$INSERT INTO school.hostel_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d912','00000000-0000-0000-0000-00000000f901','{}',0,'x')$$);

UPDATE school.hostel_state SET state='{"rooms":[{"id":"r1"},{"id":"r2"}]}'::jsonb, version=version+1, updated_by='warden-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000d912' AND branch_id='00000000-0000-0000-0000-00000000f901';
SELECT pg_temp.expect_eq('hostel runtime updates own row with matching version', (SELECT count(*) FROM school.hostel_state WHERE version=2 AND updated_by='warden-2'), 1);
UPDATE school.hostel_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000f902';
SELECT pg_temp.expect_eq('hostel runtime sees its updated row only', (SELECT count(*) FROM school.hostel_state), 1);
SELECT pg_temp.expect_fail('hostel runtime delete denied', $$DELETE FROM school.hostel_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('hostel tenant admin sees both tenant branches', (SELECT count(*) FROM school.hostel_state), 2);
SELECT pg_temp.expect_eq('hostel tenant admin cannot see other tenant', (SELECT count(*) FROM school.hostel_state WHERE tenant_id='00000000-0000-0000-0000-00000000d913'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('hostel own update persisted state and version', (SELECT count(*) FROM school.hostel_state WHERE tenant_id='00000000-0000-0000-0000-00000000d912' AND branch_id='00000000-0000-0000-0000-00000000f901' AND version=2 AND updated_by='warden-2' AND state->'rooms'->1->>'id'='r2'), 1);
SELECT pg_temp.expect_eq('hostel other branch row unchanged', (SELECT count(*) FROM school.hostel_state WHERE tenant_id='00000000-0000-0000-0000-00000000d912' AND branch_id='00000000-0000-0000-0000-00000000f902' AND version=1 AND updated_by='warden-1'), 1);
SELECT pg_temp.expect_fail('hostel owner zero version rejected', $$UPDATE school.hostel_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000f901'$$);
SELECT pg_temp.expect_fail('hostel owner negative version rejected', $$UPDATE school.hostel_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000f901'$$);
