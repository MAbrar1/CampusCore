-- Copilot RLS, grant, append-only and plan transition checks (FAM-23, migration 051).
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
 ('00000000-0000-0000-0000-00000000c9a1','00000000-0000-0000-0000-00000000d9a1','C1','Copilot Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000d9a1','C2','Copilot North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000c9a3','00000000-0000-0000-0000-00000000d9a2','C1','Other Copilot School','Asia/Karachi','active');

INSERT INTO school.copilot_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','{"defaultThreshold":60,"skills":[]}',1,'owner-1'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','{}',1,'owner-1'),
 ('00000000-0000-0000-0000-00000000d9a2','00000000-0000-0000-0000-00000000c9a3','{}',1,'owner-1');

INSERT INTO school.copilot_threads(tenant_id,branch_id,id,actor,title,language) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','00000000-0000-0000-0000-00000000a001','owner-1','Fee dues','en'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000a002','owner-1','Fee dues','en'),
 ('00000000-0000-0000-0000-00000000d9a2','00000000-0000-0000-0000-00000000c9a3','00000000-0000-0000-0000-00000000a003','owner-1','Fee dues','en');

INSERT INTO school.copilot_messages(tenant_id,branch_id,id,thread_id,actor,role,language,text,answer) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','00000000-0000-0000-0000-00000000b001','00000000-0000-0000-0000-00000000a001','owner-1','assistant','en','Total unpaid fees: Rs 5,000 from 2 student(s).','{"metric":"fee_dues","rowCount":2}'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000b002','00000000-0000-0000-0000-00000000a002','owner-1','assistant','en','Total unpaid fees: Rs 6,000 from 2 student(s).','{"metric":"fee_dues","rowCount":2}'),
 ('00000000-0000-0000-0000-00000000d9a2','00000000-0000-0000-0000-00000000c9a3','00000000-0000-0000-0000-00000000b003','00000000-0000-0000-0000-00000000a003','owner-1','assistant','en','Total unpaid fees: Rs 7,000 from 2 student(s).','{"metric":"fee_dues","rowCount":2}');

INSERT INTO school.copilot_plans(tenant_id,branch_id,id,thread_id,actor,kind,title,summary,targets,target_count,status) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','00000000-0000-0000-0000-00000000c001','00000000-0000-0000-0000-00000000a001','owner-1','send_reminders','Send fee reminders','2 guardian(s)','[{"studentId":"s1","name":"Sample One","dueMinor":5000}]',1,'prepared'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000c002','00000000-0000-0000-0000-00000000a002','owner-1','send_reminders','Send fee reminders','2 guardian(s)','[]',0,'prepared'),
 ('00000000-0000-0000-0000-00000000d9a2','00000000-0000-0000-0000-00000000c9a3','00000000-0000-0000-0000-00000000c003','00000000-0000-0000-0000-00000000a003','owner-1','send_reminders','Send fee reminders','2 guardian(s)','[]',0,'prepared');

INSERT INTO school.copilot_audit(tenant_id,branch_id,id,actor,action,detail) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','audit-c1','owner-1','copilot.query','metric=fee_dues rows=2'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','audit-c2','owner-1','copilot.query','metric=fee_dues rows=2'),
 ('00000000-0000-0000-0000-00000000d9a2','00000000-0000-0000-0000-00000000c9a3','audit-c3','owner-1','copilot.query','metric=fee_dues rows=2');

INSERT INTO school.copilot_operations(tenant_id,branch_id,operation_id,kind,hash,result) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','op-c1','copilot.ask','h1','{}'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','op-c2','copilot.ask','h2','{}');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('copilot no tenant context returns 0 state rows', (SELECT count(*) FROM school.copilot_state), 0);
SELECT pg_temp.expect_eq('copilot no tenant context returns 0 messages', (SELECT count(*) FROM school.copilot_messages), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d9a1',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000c9a1',false),
       set_config('app.tenant_admin','false',false);
SELECT pg_temp.expect_eq('copilot branch user sees one state row', (SELECT count(*) FROM school.copilot_state), 1);
SELECT pg_temp.expect_eq('copilot branch user sees own messages only', (SELECT count(*) FROM school.copilot_messages), 1);
SELECT pg_temp.expect_eq('copilot branch user sees own plan only', (SELECT count(*) FROM school.copilot_plans), 1);
SELECT pg_temp.expect_eq('copilot branch user sees own audit only', (SELECT count(*) FROM school.copilot_audit), 1);
SELECT pg_temp.expect_eq('copilot branch user sees own operations only', (SELECT count(*) FROM school.copilot_operations), 1);

SELECT pg_temp.expect_fail('copilot forged tenant state insert rejected', $$INSERT INTO school.copilot_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d9a2','00000000-0000-0000-0000-00000000c9a3','{}',1,'x')$$);
SELECT pg_temp.expect_fail('copilot other-branch message insert rejected', $$INSERT INTO school.copilot_messages(tenant_id,branch_id,id,thread_id,actor,role,language,text) VALUES ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000b0ff','00000000-0000-0000-0000-00000000a002','owner-1','assistant','en','forged')$$);
SELECT pg_temp.expect_fail('copilot message update denied', $$UPDATE school.copilot_messages SET text='changed' WHERE id='00000000-0000-0000-0000-00000000b001'$$);
SELECT pg_temp.expect_fail('copilot message delete denied', $$DELETE FROM school.copilot_messages WHERE id='00000000-0000-0000-0000-00000000b001'$$);
SELECT pg_temp.expect_fail('copilot thread delete denied', $$DELETE FROM school.copilot_threads WHERE id='00000000-0000-0000-0000-00000000a001'$$);
SELECT pg_temp.expect_fail('copilot audit update denied', $$UPDATE school.copilot_audit SET detail='changed' WHERE id='audit-c1'$$);
SELECT pg_temp.expect_fail('copilot operation delete denied', $$DELETE FROM school.copilot_operations WHERE operation_id='op-c1'$$);

-- Plan payload is immutable and status moves forward only.
SELECT pg_temp.expect_fail('copilot plan payload update denied', $$UPDATE school.copilot_plans SET targets='[]', version=version+1 WHERE id='00000000-0000-0000-0000-00000000c001'$$);
SELECT pg_temp.expect_fail('copilot plan skip to undone denied', $$UPDATE school.copilot_plans SET status='undone', undone_at=now(), version=version+1 WHERE id='00000000-0000-0000-0000-00000000c001'$$);
SELECT pg_temp.expect_fail('copilot plan version must increase', $$UPDATE school.copilot_plans SET status='executed', approved_by='owner-1', decided_at=now() WHERE id='00000000-0000-0000-0000-00000000c001'$$);
UPDATE school.copilot_plans SET status='executed', approved_by='owner-1', decided_at=now(), version=version+1
WHERE tenant_id='00000000-0000-0000-0000-00000000d9a1' AND branch_id='00000000-0000-0000-0000-00000000c9a1' AND id='00000000-0000-0000-0000-00000000c001';

INSERT INTO school.copilot_action_events(tenant_id,branch_id,id,plan_id,student_id,event,actor) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a1','00000000-0000-0000-0000-00000000e001','00000000-0000-0000-0000-00000000c001','00000000-0000-4000-8000-000000000001','queued','owner-1');
SELECT pg_temp.expect_eq('copilot action event visible to its branch', (SELECT count(*) FROM school.copilot_action_events), 1);
SELECT pg_temp.expect_fail('copilot action event update denied', $$UPDATE school.copilot_action_events SET event='cancelled' WHERE id='00000000-0000-0000-0000-00000000e001'$$);
SELECT pg_temp.expect_fail('copilot action event delete denied', $$DELETE FROM school.copilot_action_events WHERE id='00000000-0000-0000-0000-00000000e001'$$);
SELECT pg_temp.expect_fail('copilot second decision on executed plan denied', $$UPDATE school.copilot_plans SET status='rejected', version=version+1 WHERE id='00000000-0000-0000-0000-00000000c001'$$);
UPDATE school.copilot_plans SET status='undone', undone_at=now(), version=version+1
WHERE tenant_id='00000000-0000-0000-0000-00000000d9a1' AND branch_id='00000000-0000-0000-0000-00000000c9a1' AND id='00000000-0000-0000-0000-00000000c001';
SELECT pg_temp.expect_fail('copilot undone plan is terminal', $$UPDATE school.copilot_plans SET status='executed', version=version+1 WHERE id='00000000-0000-0000-0000-00000000c001'$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('copilot tenant admin sees both tenant branches', (SELECT count(*) FROM school.copilot_state), 2);
SELECT pg_temp.expect_eq('copilot tenant admin cannot see other tenant', (SELECT count(*) FROM school.copilot_state WHERE tenant_id='00000000-0000-0000-0000-00000000d9a2'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('copilot plan status persisted as undone', (SELECT count(*) FROM school.copilot_plans WHERE id='00000000-0000-0000-0000-00000000c001' AND status='undone' AND version=3), 1);
SELECT pg_temp.expect_eq('copilot other branch plan unchanged', (SELECT count(*) FROM school.copilot_plans WHERE id='00000000-0000-0000-0000-00000000c002' AND status='prepared' AND version=1), 1);

-- Migration 054: a question and its answer share created_at, so seq decides
-- their order even when the answer id sorts first.
INSERT INTO school.copilot_messages(tenant_id,branch_id,id,thread_id,actor,role,language,text,seq,created_at) VALUES
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000b000','00000000-0000-0000-0000-00000000a002','owner-1','assistant','en','Answer','2','2027-01-01T00:00:00Z'),
 ('00000000-0000-0000-0000-00000000d9a1','00000000-0000-0000-0000-00000000c9a2','00000000-0000-0000-0000-00000000b0ff','00000000-0000-0000-0000-00000000a002','owner-1','user','en','Question','1','2027-01-01T00:00:00Z');
SELECT pg_temp.expect_eq('copilot message seq keeps question before answer',
  (SELECT count(*) FROM (
     SELECT id FROM school.copilot_messages
     WHERE tenant_id='00000000-0000-0000-0000-00000000d9a1' AND branch_id='00000000-0000-0000-0000-00000000c9a2'
       AND thread_id='00000000-0000-0000-0000-00000000a002'
     ORDER BY created_at ASC, seq ASC, id ASC LIMIT 1) first_row
   WHERE id='00000000-0000-0000-0000-00000000b0ff'), 1);
