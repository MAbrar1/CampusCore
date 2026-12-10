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

SET ROLE cc_api_runtime;
-- 1. no tenant context => zero rows, no error
SELECT pg_temp.expect_eq('no tenant GUC returns 0 rows', (SELECT count(*) FROM school.students), 0);
-- 2. tenant admin sees only own tenant
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-0000000000a1',false), set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('tenant admin sees own 2 students', (SELECT count(*) FROM school.students), 2);
-- 3. branch scoped user
SELECT set_config('app.tenant_admin','false',false), set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b1',false);
SELECT pg_temp.expect_eq('branch user sees 1 student', (SELECT count(*) FROM school.students), 1);
SELECT pg_temp.expect_eq('branch user sees 1 branch', (SELECT count(*) FROM school.branches), 1);
-- 4. forged tenant insert rejected
SELECT pg_temp.expect_fail('forged tenant insert', $$INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES ('00000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000b3','9','Forged','active')$$);
SELECT pg_temp.expect_fail('other branch insert', $$INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b2','9','Wrong branch','active')$$);
-- 5. cross-tenant FK impossible (branch of tenant a2 under tenant a1)
SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_fail('cross-tenant FK', $$INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b3','8','X','active')$$);
-- 6. ledger append-only
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id)
 VALUES ('00000000-0000-0000-0000-0000000000e1','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',500000,'PKR','R1','k1','00000000-0000-0000-0000-0000000000f1');
SELECT pg_temp.expect_fail('ledger update rejected', $$UPDATE school.fee_ledger_entries SET amount_minor=1$$);
SELECT pg_temp.expect_fail('ledger delete rejected', $$DELETE FROM school.fee_ledger_entries$$);
RESET ROLE;
SELECT pg_temp.expect_fail('ledger truncate rejected', $$TRUNCATE school.fee_ledger_entries$$);
SET ROLE cc_api_runtime;
SELECT pg_temp.expect_fail('duplicate idempotency key', $$INSERT INTO school.fee_ledger_entries(tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',100,'PKR','R2','k1','00000000-0000-0000-0000-0000000000f1')$$);
SELECT pg_temp.expect_fail('negative payment rejected', $$INSERT INTO school.fee_ledger_entries(tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',-100,'PKR','R3','k3','00000000-0000-0000-0000-0000000000f1')$$);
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
