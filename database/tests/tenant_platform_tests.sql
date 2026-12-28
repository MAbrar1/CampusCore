-- Executed by tests/run.sh as superuser after all migrations. Prints PASS/FAIL per check.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

-- fixtures (superuser bypasses RLS)
INSERT INTO school.branches(id,tenant_id,branch_code,branch_name,timezone_id,status) VALUES
 ('00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000a1','B1','Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000a1','B2','North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-0000000000b3','00000000-0000-0000-0000-0000000000a2','B1','Other school','Asia/Karachi','active');
INSERT INTO school.students(id,tenant_id,branch_id,admission_number,legal_name,status) VALUES
 ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','1','Sample One','active'),
 ('00000000-0000-0000-0000-0000000000c2','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b2','2','Sample Two','active'),
 ('00000000-0000-0000-0000-0000000000c3','00000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000b3','1','Sample Three','active');
INSERT INTO school.class_groups(id,tenant_id,branch_id,academic_year,grade_label,section_label,status) VALUES
 ('00000000-0000-0000-0000-0000000000c8','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','2026-2027','Grade 5','A','active');
INSERT INTO school.attendance_sessions(id,tenant_id,branch_id,class_group_id,session_date,session_code,state,created_by) VALUES
 ('00000000-0000-0000-0000-0000000000d8','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c8','2026-12-15','morning','open','00000000-0000-0000-0000-0000000000f1');
INSERT INTO school.attendance_events(id,tenant_id,branch_id,session_id,student_id,status,actor_user_id,source,event_at,operation_id) VALUES
 ('00000000-0000-0000-0000-0000000000e8','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d8','00000000-0000-0000-0000-0000000000c1','present','00000000-0000-0000-0000-0000000000f1','manual','2026-12-15T08:00:00Z','00000000-0000-0000-0000-0000000000e9');

SET ROLE cc_api_runtime;
-- 1. no tenant context => zero rows, no error
SELECT pg_temp.expect_eq('no tenant GUC returns 0 rows', (SELECT count(*) FROM school.students), 0);
-- 2. tenant admin sees only own tenant
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-0000000000a1',false), set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('tenant admin sees own 2 students', (SELECT count(*) FROM school.students), 2);
-- 2b. cross-tenant read, update and delete are all impossible (DAT-02)
SELECT pg_temp.expect_eq('cross-tenant read blocked', (SELECT count(*) FROM school.students WHERE tenant_id = '00000000-0000-0000-0000-0000000000a2'), 0);
WITH u AS (UPDATE school.students SET legal_name = 'Tampered' WHERE id = '00000000-0000-0000-0000-0000000000c3' RETURNING 1)
SELECT pg_temp.expect_eq('cross-tenant update blocked', (SELECT count(*) FROM u), 0);
WITH d AS (DELETE FROM school.students WHERE id = '00000000-0000-0000-0000-0000000000c3' RETURNING 1)
SELECT pg_temp.expect_eq('cross-tenant delete blocked', (SELECT count(*) FROM d), 0);
-- 3. branch scoped user
SELECT set_config('app.tenant_admin','false',false), set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b1',false);
SELECT pg_temp.expect_eq('branch user sees 1 student', (SELECT count(*) FROM school.students), 1);
SELECT pg_temp.expect_eq('branch user sees 1 branch', (SELECT count(*) FROM school.branches), 1);
-- 3b. a new guardian can be created before its link, but a branch user cannot link it
-- to a student in another branch (migration 016 / guardians_branch_scope).
INSERT INTO school.guardians(id,tenant_id,display_name) VALUES
 ('00000000-0000-0000-0000-0000000000f9','00000000-0000-0000-0000-0000000000a1','Branch One Guardian');
SELECT pg_temp.expect_fail('cross-branch guardian link rejected', $$INSERT INTO school.student_guardians(tenant_id,student_id,guardian_id,relationship_code) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000c2','00000000-0000-0000-0000-0000000000f9','parent')$$);
INSERT INTO school.student_guardians(tenant_id,student_id,guardian_id,relationship_code) VALUES
 ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000f9','parent');
SELECT pg_temp.expect_eq('same-branch guardian link allowed', (SELECT count(*) FROM school.student_guardians WHERE guardian_id = '00000000-0000-0000-0000-0000000000f9'), 1);
-- 4. forged tenant insert rejected
SELECT pg_temp.expect_fail('forged tenant insert', $$INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES ('00000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000b3','9','Forged','active')$$);
SELECT pg_temp.expect_fail('other branch insert', $$INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b2','9','Wrong branch','active')$$);
-- 5. cross-tenant FK impossible (branch of tenant a2 under tenant a1)
SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_fail('cross-tenant FK', $$INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b3','8','X','active')$$);
-- 6. ledger append-only
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method)
 VALUES ('00000000-0000-0000-0000-0000000000e1','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',500000,'PKR','R1','k1','00000000-0000-0000-0000-0000000000f1','cash');
SELECT pg_temp.expect_fail('ledger update rejected', $$UPDATE school.fee_ledger_entries SET amount_minor=1$$);
SELECT pg_temp.expect_fail('ledger delete rejected', $$DELETE FROM school.fee_ledger_entries$$);
RESET ROLE;
SELECT pg_temp.expect_fail('ledger truncate rejected', $$TRUNCATE school.fee_ledger_entries$$);
SET ROLE cc_api_runtime;
-- 6b. attendance events are append-only under the runtime role
SELECT pg_temp.expect_fail('attendance event update rejected', $$UPDATE school.attendance_events SET status='absent'$$);
SELECT pg_temp.expect_fail('attendance event delete rejected', $$DELETE FROM school.attendance_events$$);
SELECT pg_temp.expect_fail('attendance event truncate rejected', $$TRUNCATE school.attendance_events$$);
SELECT pg_temp.expect_eq('attendance event still present', (SELECT count(*) FROM school.attendance_events), 1);
-- 6c. gate collector approvals are append-only history under the runtime role
INSERT INTO school.gate_collector_approvals
  (tenant_id,branch_id,student_id,collector_id,display_name,relationship,approved)
VALUES
  ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','collector-history-1','Approved Collector','mother',true),
  ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','collector-history-1','Updated Collector','mother',false);
SELECT pg_temp.expect_eq('gate collector approvals append history', (SELECT count(*) FROM school.gate_collector_approvals WHERE collector_id = 'collector-history-1'), 2);
SELECT pg_temp.expect_fail('gate collector approval update rejected', $$UPDATE school.gate_collector_approvals SET approved = true WHERE collector_id = 'collector-history-1'$$);
SELECT pg_temp.expect_fail('gate collector approval delete rejected', $$DELETE FROM school.gate_collector_approvals WHERE collector_id = 'collector-history-1'$$);
-- 6d. brand versions and activations are immutable/append-only under the runtime role
INSERT INTO school.brand_versions
  (tenant_id, version, name_latin, name_urdu, logo_url, primary_color, receipt_footer, id_footer, published_by)
VALUES
  ('00000000-0000-0000-0000-0000000000a1', 1, 'Sample School', 'نمونہ سکول', 'tenant/logo.png', '#0B6B58', 'Receipt footer', 'ID footer', 'admin-1');
INSERT INTO school.brand_activations (tenant_id, version, action, activated_by)
VALUES ('00000000-0000-0000-0000-0000000000a1', 1, 'publish', 'admin-1');
INSERT INTO school.brand_activations (tenant_id, version, action, activated_by)
VALUES ('00000000-0000-0000-0000-0000000000a1', 1, 'rollback', 'admin-2');
SELECT pg_temp.expect_eq('brand activations append history', (SELECT count(*) FROM school.brand_activations WHERE tenant_id = '00000000-0000-0000-0000-0000000000a1'), 2);
SELECT pg_temp.expect_eq('brand cross-tenant read blocked', (SELECT count(*) FROM school.brand_versions WHERE tenant_id = '00000000-0000-0000-0000-0000000000a2'), 0);
SELECT pg_temp.expect_fail('brand version update rejected', $$UPDATE school.brand_versions SET name_latin = 'Tampered' WHERE version = 1$$);
SELECT pg_temp.expect_fail('brand version delete rejected', $$DELETE FROM school.brand_versions WHERE version = 1$$);
SELECT pg_temp.expect_fail('brand version truncate rejected', $$TRUNCATE school.brand_versions$$);
SELECT pg_temp.expect_fail('brand activation update rejected', $$UPDATE school.brand_activations SET action = 'publish' WHERE action = 'rollback'$$);
SELECT pg_temp.expect_fail('brand activation delete rejected', $$DELETE FROM school.brand_activations WHERE action = 'rollback'$$);
SELECT pg_temp.expect_fail('brand activation truncate rejected', $$TRUNCATE school.brand_activations$$);
SELECT pg_temp.expect_fail('brand malformed colour rejected by constraint', $$INSERT INTO school.brand_versions
  (tenant_id, version, name_latin, name_urdu, logo_url, primary_color, published_by)
VALUES ('00000000-0000-0000-0000-0000000000a1', 2, 'Bad', 'برا', 'tenant/logo.png', 'green', 'admin-1')$$);
SELECT pg_temp.expect_fail('duplicate idempotency key', $$INSERT INTO school.fee_ledger_entries(tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',100,'PKR','R2','k1','00000000-0000-0000-0000-0000000000f1','cash')$$);
SELECT pg_temp.expect_fail('negative payment rejected', $$INSERT INTO school.fee_ledger_entries(tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',-100,'PKR','R3','k3','00000000-0000-0000-0000-0000000000f1','cash')$$);
SELECT pg_temp.expect_fail('reversal without reference', $$INSERT INTO school.fee_ledger_entries(tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','reversal',-500000,'PKR','R4','k4','00000000-0000-0000-0000-0000000000f1')$$);
-- 7. double-entry: unbalanced journal fails at commit; balanced passes
INSERT INTO school.ledger_accounts(id,tenant_id,code,name,kind) VALUES
 ('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1','1000','Cash','asset'),
 ('00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000a1','4000','Fee income','income');
BEGIN;
INSERT INTO school.journals(id,tenant_id,branch_id,currency,idempotency_key,posted_by) VALUES ('00000000-0000-0000-0000-0000000000a9','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','PKR','j-bad','00000000-0000-0000-0000-0000000000f1');
INSERT INTO school.journal_lines VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a9',1,'00000000-0000-0000-0000-0000000000d1',100,0);
INSERT INTO school.journal_lines VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a9',2,'00000000-0000-0000-0000-0000000000d2',0,90);
DO $$ BEGIN SET CONSTRAINTS ALL IMMEDIATE; RAISE NOTICE 'FAIL unbalanced journal accepted'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS unbalanced journal rejected'; END $$;
ROLLBACK;
BEGIN;
INSERT INTO school.journals(id,tenant_id,branch_id,currency,idempotency_key,posted_by) VALUES ('00000000-0000-0000-0000-0000000000a8','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','PKR','j-ok','00000000-0000-0000-0000-0000000000f1');
INSERT INTO school.journal_lines VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a8',1,'00000000-0000-0000-0000-0000000000d1',100,0);
INSERT INTO school.journal_lines VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a8',2,'00000000-0000-0000-0000-0000000000d2',0,100);
DO $$ BEGIN SET CONSTRAINTS ALL IMMEDIATE; RAISE NOTICE 'PASS balanced journal accepted'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'FAIL balanced journal rejected: %', SQLERRM; END $$;
COMMIT;
SELECT pg_temp.expect_fail('journal line update rejected', $$UPDATE school.journal_lines SET debit_minor = 5$$);
-- 8. roles
SELECT pg_temp.expect_fail('tenant role platform_admin rejected', $$INSERT INTO school.roles(tenant_id,role_code,display_label) VALUES ('00000000-0000-0000-0000-0000000000a1','platform_admin','x')$$);
SELECT pg_temp.expect_fail('tenant role super_admin rejected', $$INSERT INTO school.roles(tenant_id,role_code,display_label) VALUES ('00000000-0000-0000-0000-0000000000a1','Super_Admin','x')$$);
SELECT school.seed_system_roles('00000000-0000-0000-0000-0000000000a1');
SELECT pg_temp.expect_eq('19 system roles seeded', (SELECT count(*) FROM school.roles WHERE is_system_role), 19);
-- 9. receipts & restricted domains
SELECT pg_temp.expect_fail('duplicate receipt number', $$INSERT INTO school.receipts(tenant_id,branch_id,receipt_number,student_id,ledger_entry_id,amount_minor,issued_by) SELECT '00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1',7,'00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000e1',1,'00000000-0000-0000-0000-0000000000f1' FROM generate_series(1,2)$$);
SELECT pg_temp.expect_eq('safeguarding hidden without permission', (SELECT count(*) FROM school.safeguarding_cases), 0);
SELECT pg_temp.expect_fail('safeguarding insert without permission', $$INSERT INTO school.safeguarding_cases(tenant_id,branch_id,student_id,summary_enc,state,opened_by) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','\x00','open','00000000-0000-0000-0000-0000000000f1')$$);
SELECT set_config('app.permissions','safeguarding.read',false);
INSERT INTO school.safeguarding_cases(tenant_id,branch_id,student_id,summary_enc,state,opened_by) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','\x00','open','00000000-0000-0000-0000-0000000000f1');
SELECT pg_temp.expect_eq('safeguarding visible with permission', (SELECT count(*) FROM school.safeguarding_cases), 1);
-- 10. consent append-only, tenant audit chain
INSERT INTO school.consent_records(tenant_id,subject_type,subject_id,purpose,policy_version,decision,recorded_by) VALUES ('00000000-0000-0000-0000-0000000000a1','guardian','00000000-0000-0000-0000-0000000000c1','sms','v1','granted','00000000-0000-0000-0000-0000000000f1');
SELECT pg_temp.expect_fail('consent update rejected', $$UPDATE school.consent_records SET decision='withdrawn'$$);
INSERT INTO school.tenant_audit_events(tenant_id,actor_user_id,action,target_type,target_id,request_id) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000f1','a','t','1','r1'),('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000f1','b','t','2','r2');
SELECT pg_temp.expect_eq('tenant audit seq assigned', (SELECT max(seq) FROM school.tenant_audit_events), 2);
RESET ROLE;
-- 11. platform checks
INSERT INTO platform.platform_users(id,subject_id,email_normalized,display_name,status,mfa_level) VALUES ('00000000-0000-0000-0000-0000000000aa','s1','a@example.invalid','Operator','active','passkey');
INSERT INTO platform.tenants(id,tenant_code,status,created_by_platform_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','T1','trial','00000000-0000-0000-0000-0000000000aa');
SELECT pg_temp.expect_fail('trial 9 days rejected', $$INSERT INTO platform.trials(tenant_id,state,granted_days,policy_json,created_by_platform_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','active',9,'{}','00000000-0000-0000-0000-0000000000aa')$$);
SELECT pg_temp.expect_fail('trial 16 days rejected', $$INSERT INTO platform.trials(tenant_id,state,granted_days,policy_json,created_by_platform_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','active',16,'{}','00000000-0000-0000-0000-0000000000aa')$$);
INSERT INTO platform.trials(tenant_id,state,granted_days,policy_json,created_by_platform_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','active',14,'{}','00000000-0000-0000-0000-0000000000aa');
SELECT pg_temp.expect_fail('invalid trial state rejected', $$UPDATE platform.trials SET state='paused_forever'$$);
SELECT pg_temp.expect_fail('old role code rejected', $$INSERT INTO platform.platform_roles(role_code,permissions_json) VALUES ('support_operator','[]')$$);
SELECT pg_temp.expect_eq('6 platform roles seeded', (SELECT count(*) FROM platform.platform_roles), 6);
SELECT pg_temp.expect_fail('dual control self-approval rejected', $$INSERT INTO platform.dual_control_requests(action,requested_by,approved_by,reason,expires_at) VALUES ('purge','00000000-0000-0000-0000-0000000000aa','00000000-0000-0000-0000-0000000000aa','x', now()+interval '1 day')$$);
INSERT INTO platform.audit_events(action,target_type,target_id,request_id) VALUES ('a','t','1','r1'),('b','t','2','r2'),('c','t','3','r3');
SELECT pg_temp.expect_eq('platform chain intact', coalesce(platform.verify_audit_chain('platform'),-1), -1);
SELECT pg_temp.expect_fail('platform audit update rejected', $$UPDATE platform.audit_events SET reason='x'$$);
SELECT pg_temp.expect_fail('platform audit truncate rejected', $$TRUNCATE platform.audit_events$$);
ALTER TABLE platform.audit_events DISABLE TRIGGER platform_audit_no_update;
UPDATE platform.audit_events SET reason='tampered' WHERE seq=2;
ALTER TABLE platform.audit_events ENABLE TRIGGER platform_audit_no_update;
SELECT pg_temp.expect_eq('tampered chain detected at seq 2', platform.verify_audit_chain('platform'), 2);
SET ROLE cc_api_runtime;
SELECT pg_temp.expect_fail('tenant runtime cannot read platform schema', $$SELECT * FROM platform.tenants$$);

RESET ROLE;
-- 12. CON-02: Tenant Admin invites are hashed, single use, immutable and never deleted.
INSERT INTO platform.tenant_admin_invites
  (id,tenant_id,email_normalized,role_code,token_hash,created_by_platform_user_id,expires_at)
VALUES ('00000000-0000-0000-0000-000000000201','00000000-0000-0000-0000-0000000000a1',
  'admin@example.invalid','tenant_admin',decode(repeat('ab',32),'hex'),
  '00000000-0000-0000-0000-0000000000aa', now() + interval '2 days');
SELECT pg_temp.expect_fail('invite cannot grant a platform role', $$INSERT INTO platform.tenant_admin_invites(tenant_id,email_normalized,role_code,token_hash,created_by_platform_user_id,expires_at) VALUES ('00000000-0000-0000-0000-0000000000a1','role@example.invalid','super_admin',decode(repeat('cd',32),'hex'),'00000000-0000-0000-0000-0000000000aa', now() + interval '1 day')$$);
SELECT pg_temp.expect_fail('invite token hash must be 32 bytes', $$INSERT INTO platform.tenant_admin_invites(tenant_id,email_normalized,role_code,token_hash,created_by_platform_user_id,expires_at) VALUES ('00000000-0000-0000-0000-0000000000a1','short@example.invalid','tenant_admin',decode(repeat('cd',16),'hex'),'00000000-0000-0000-0000-0000000000aa', now() + interval '1 day')$$);
SELECT pg_temp.expect_fail('invite address must be normalized', $$INSERT INTO platform.tenant_admin_invites(tenant_id,email_normalized,role_code,token_hash,created_by_platform_user_id,expires_at) VALUES ('00000000-0000-0000-0000-0000000000a1','NotNormalized@example.invalid','tenant_admin',decode(repeat('ef',32),'hex'),'00000000-0000-0000-0000-0000000000aa', now() + interval '1 day')$$);
SELECT pg_temp.expect_fail('one live invite per address', $$INSERT INTO platform.tenant_admin_invites(tenant_id,email_normalized,role_code,token_hash,created_by_platform_user_id,expires_at) VALUES ('00000000-0000-0000-0000-0000000000a1','admin@example.invalid','tenant_admin',decode(repeat('12',32),'hex'),'00000000-0000-0000-0000-0000000000aa', now() + interval '1 day')$$);
SELECT pg_temp.expect_fail('invite terms are immutable', $$UPDATE platform.tenant_admin_invites SET expires_at = expires_at + interval '1 day'$$);
UPDATE platform.tenant_admin_invites SET accepted_at = now(), accepted_by_subject = 'subject-9'
 WHERE id = '00000000-0000-0000-0000-000000000201';
SELECT pg_temp.expect_eq('accepted invite recorded once', (SELECT count(*) FROM platform.tenant_admin_invites WHERE accepted_by_subject = 'subject-9'), 1);
SELECT pg_temp.expect_fail('accepted invite is final', $$UPDATE platform.tenant_admin_invites SET accepted_at = NULL, accepted_by_subject = NULL WHERE id = '00000000-0000-0000-0000-000000000201'$$);
SELECT pg_temp.expect_fail('invite delete rejected', $$DELETE FROM platform.tenant_admin_invites WHERE id = '00000000-0000-0000-0000-000000000201'$$);
SET ROLE cc_api_runtime;
SELECT pg_temp.expect_fail('tenant runtime cannot read invites', $$SELECT * FROM platform.tenant_admin_invites$$);

RESET ROLE;
-- 13. CON-03: branch provisioning columns, unique code and archive-only retirement.
INSERT INTO platform.tenant_branches
  (id,tenant_id,branch_code,branch_name,timezone_id,status,assigned_by)
VALUES ('00000000-0000-0000-0000-000000000301','00000000-0000-0000-0000-0000000000a1',
  'main','Main Campus','Asia/Karachi','provisioning','00000000-0000-0000-0000-0000000000aa');
SELECT pg_temp.expect_fail('branch name length enforced', $$INSERT INTO platform.tenant_branches(tenant_id,branch_code,branch_name,timezone_id,status,assigned_by) VALUES ('00000000-0000-0000-0000-0000000000a1','tiny','A','Asia/Karachi','provisioning','00000000-0000-0000-0000-0000000000aa')$$);
SELECT pg_temp.expect_fail('blank branch timezone rejected', $$INSERT INTO platform.tenant_branches(tenant_id,branch_code,branch_name,timezone_id,status,assigned_by) VALUES ('00000000-0000-0000-0000-0000000000a1','tz','Time Zone','   ','provisioning','00000000-0000-0000-0000-0000000000aa')$$);
SELECT pg_temp.expect_fail('duplicate branch code rejected', $$INSERT INTO platform.tenant_branches(tenant_id,branch_code,branch_name,timezone_id,status,assigned_by) VALUES ('00000000-0000-0000-0000-0000000000a1','main','Second Main','Asia/Karachi','provisioning','00000000-0000-0000-0000-0000000000aa')$$);
UPDATE platform.tenant_branches SET status='retired' WHERE id='00000000-0000-0000-0000-000000000301';
SELECT pg_temp.expect_eq('branch archived not deleted', (SELECT count(*) FROM platform.tenant_branches WHERE id='00000000-0000-0000-0000-000000000301' AND status='retired'), 1);
-- 14. CON-04: the retention wait needs a persisted purge schedule.
SELECT pg_temp.expect_eq('trial purge schedule persisted', (SELECT count(*) FROM information_schema.columns WHERE table_schema='platform' AND table_name='trials' AND column_name='purge_scheduled_at'), 1);
