-- AI copilot chat threads RLS and append-only checks (FAM-23, migration 049).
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
 ('00000000-0000-0000-0000-00000000c101','00000000-0000-0000-0000-00000000c020','C1','Copilot Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000c102','00000000-0000-0000-0000-00000000c020','C2','Copilot North','Asia/Karachi','active');

INSERT INTO school.ai_threads(tenant_id,branch_id,id,title,created_by) VALUES
 ('00000000-0000-0000-0000-00000000c020','00000000-0000-0000-0000-00000000c101','00000000-0000-0000-0000-00000000e101','Attendance chat','teacher-1'),
 ('00000000-0000-0000-0000-00000000c020','00000000-0000-0000-0000-00000000c102','00000000-0000-0000-0000-00000000e102','North chat','teacher-1');

INSERT INTO school.ai_messages(tenant_id,branch_id,thread_id,id,role,body) VALUES
 ('00000000-0000-0000-0000-00000000c020','00000000-0000-0000-0000-00000000c101','00000000-0000-0000-0000-00000000e101','00000000-0000-0000-0000-00000000f101','user','{"text":"How many students in class 7-B?"}'),
 ('00000000-0000-0000-0000-00000000c020','00000000-0000-0000-0000-00000000c102','00000000-0000-0000-0000-00000000e102','00000000-0000-0000-0000-00000000f102','user','{"text":"Another chat"}');

SET ROLE cc_api_runtime;
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000c020',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000c101',false),
       set_config('app.tenant_admin','false',false);
SELECT pg_temp.expect_eq('copilot branch user sees own thread only', (SELECT count(*) FROM school.ai_threads), 1);
SELECT pg_temp.expect_eq('copilot branch user sees own messages only', (SELECT count(*) FROM school.ai_messages), 1);
SELECT pg_temp.expect_fail('copilot other-branch thread insert rejected', $$INSERT INTO school.ai_threads(tenant_id,branch_id,id,title,created_by) VALUES ('00000000-0000-0000-0000-00000000c020','00000000-0000-0000-0000-00000000c102','00000000-0000-0000-0000-00000000e199','Forged','x')$$);
SELECT pg_temp.expect_fail('copilot message update denied', $$UPDATE school.ai_messages SET body='{}'$$);
SELECT pg_temp.expect_fail('copilot message delete denied', $$DELETE FROM school.ai_messages$$);
UPDATE school.ai_threads SET updated_at=now();
SELECT pg_temp.expect_eq('copilot thread update allowed', (SELECT count(*) FROM school.ai_threads WHERE title='Attendance chat'), 1);
RESET ROLE;

SET ROLE cc_api_runtime;
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000c020',false),
       set_config('app.branch_ids','',false),
       set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('copilot tenant admin sees both threads', (SELECT count(*) FROM school.ai_threads), 2);
RESET ROLE;
