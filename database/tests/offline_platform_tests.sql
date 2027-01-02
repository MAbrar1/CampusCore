-- Offline Platform Layer RLS and append-only checks (SLC-004: OF-08, OF-15).
-- Executed by tests/run.sh as superuser after all migrations. Prints PASS/FAIL.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO platform.platform_users (id, subject_id, email_normalized, display_name, status, mfa_level)
VALUES ('00000000-0000-0000-0000-00000000f9b1','sql-offline-owner','sql-offline-owner@example.invalid','SQL Offline Owner','active','mfa');
INSERT INTO platform.tenants (id, tenant_code, status, created_by_platform_user_id)
VALUES ('00000000-0000-0000-0000-00000000f1a1','off-sql','active','00000000-0000-0000-0000-00000000f9b1'),
       ('00000000-0000-0000-0000-00000000f1a2','off-sql-other','active','00000000-0000-0000-0000-00000000f9b1');
INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
VALUES ('00000000-0000-0000-0000-00000000f2a1','00000000-0000-0000-0000-00000000f1a1','off-a','Offline Campus A','Asia/Karachi','active'),
       ('00000000-0000-0000-0000-00000000f2a2','00000000-0000-0000-0000-00000000f1a1','off-b','Offline Campus B','Asia/Karachi','active'),
       ('00000000-0000-0000-0000-00000000f2a3','00000000-0000-0000-0000-00000000f1a2','off-c','Offline Other','Asia/Karachi','active');

INSERT INTO platform.entitlement_snapshots (tenant_id, version, policy_hash, payload_json, key_id, signature)
VALUES ('00000000-0000-0000-0000-00000000f1a1', 1, '\x010203',
        '{"planCode":"standard","features":{"offline_platform":true},"permissions":["offline.read","offline.write"]}'::jsonb,
        'test-key', '\x040506');

INSERT INTO school.offline_ocr_confirmations
  (id, tenant_id, branch_id, operation_id, document_kind, fields, payload_hash, actor_user_id)
VALUES ('00000000-0000-0000-0000-00000000f3a1','00000000-0000-0000-0000-00000000f1a1','00000000-0000-0000-0000-00000000f2a1',
        'sql-ocr-1','register','[{"key":"name","value":"Test Learner","confidence":91,"confirmed":true}]',
        repeat('a',64),'00000000-0000-0000-0000-00000000f4a1'),
       ('00000000-0000-0000-0000-00000000f3a2','00000000-0000-0000-0000-00000000f1a1','00000000-0000-0000-0000-00000000f2a2',
        'sql-ocr-2','cnic','[{"key":"cnic","value":"35202-1234567-1","confidence":88,"confirmed":true}]',
        repeat('b',64),'00000000-0000-0000-0000-00000000f4a1'),
       ('00000000-0000-0000-0000-00000000f3a3','00000000-0000-0000-0000-00000000f1a2','00000000-0000-0000-0000-00000000f2a3',
        'sql-ocr-3','register','[{"key":"name","value":"Other Learner","confidence":88,"confirmed":true}]',
        repeat('c',64),'00000000-0000-0000-0000-00000000f4a1');

INSERT INTO school.offline_self_test_reports
  (id, tenant_id, branch_id, operation_id, device_id, checks, healthy, payload_hash, actor_user_id)
VALUES ('00000000-0000-0000-0000-00000000f3b1','00000000-0000-0000-0000-00000000f1a1','00000000-0000-0000-0000-00000000f2a1',
        'sql-self-1','device-1','[{"name":"local_database","status":"pass","detail":"ok","observed":true}]',
        true, repeat('d',64),'00000000-0000-0000-0000-00000000f4a1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('offline no tenant context returns no OCR rows', (SELECT count(*) FROM school.offline_ocr_confirmations), 0);
SELECT pg_temp.expect_eq('offline no tenant context returns no self-test rows', (SELECT count(*) FROM school.offline_self_test_reports), 0);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000f1a1',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000f2a1',false);
SELECT pg_temp.expect_eq('offline tenant and branch see own OCR row only', (SELECT count(*) FROM school.offline_ocr_confirmations), 1);
SELECT pg_temp.expect_eq('offline tenant and branch hide other branch OCR row', (SELECT count(*) FROM school.offline_ocr_confirmations WHERE branch_id='00000000-0000-0000-0000-00000000f2a2'), 0);
SELECT pg_temp.expect_eq('offline tenant and branch hide other tenant OCR row', (SELECT count(*) FROM school.offline_ocr_confirmations WHERE tenant_id='00000000-0000-0000-0000-00000000f1a2'), 0);
SELECT pg_temp.expect_eq('offline latest entitlement scope reads own snapshot', (SELECT CASE WHEN (school.tenant_offline_entitlement()->'features'->>'offline_platform')::boolean THEN 1 ELSE 0 END), 1);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000f1a2',false);
SELECT pg_temp.expect_eq('offline other tenant reads no own snapshot', COALESCE((school.tenant_offline_entitlement() IS NULL), false)::int, 1);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000f1a1',false);
SELECT pg_temp.expect_fail('offline forged tenant OCR insert rejected', $$INSERT INTO school.offline_ocr_confirmations (tenant_id, branch_id, operation_id, document_kind, fields, payload_hash, actor_user_id) VALUES ('00000000-0000-0000-0000-00000000f1a2','00000000-0000-0000-0000-00000000f2a3','forged','register','[{"key":"name","value":"x","confidence":1,"confirmed":true}]',repeat('e',64),'00000000-0000-0000-0000-00000000f4a1')$$);
SELECT pg_temp.expect_fail('offline duplicate operation id rejected', $$INSERT INTO school.offline_ocr_confirmations (tenant_id, branch_id, operation_id, document_kind, fields, payload_hash, actor_user_id) VALUES ('00000000-0000-0000-0000-00000000f1a1','00000000-0000-0000-0000-00000000f2a1','sql-ocr-1','register','[{"key":"name","value":"x","confidence":1,"confirmed":true}]',repeat('e',64),'00000000-0000-0000-0000-00000000f4a1')$$);
SELECT pg_temp.expect_fail('offline runtime update OCR denied', $$UPDATE school.offline_ocr_confirmations SET operation_id='changed' WHERE id='00000000-0000-0000-0000-00000000f3a1'$$);
SELECT pg_temp.expect_fail('offline runtime delete self-test denied', $$DELETE FROM school.offline_self_test_reports WHERE id='00000000-0000-0000-0000-00000000f3b1'$$);
RESET ROLE;

SELECT pg_temp.expect_eq('offline OCR rows persisted', (SELECT count(*) FROM school.offline_ocr_confirmations), 3);
SELECT pg_temp.expect_eq('offline self-test row persisted', (SELECT count(*) FROM school.offline_self_test_reports), 1);
SELECT pg_temp.expect_fail('offline self-test checks must be an array', $$UPDATE school.offline_self_test_reports SET checks='{}'::jsonb WHERE id='00000000-0000-0000-0000-00000000f3b1'$$);
SELECT pg_temp.expect_fail('offline OCR fields must be an array', $$UPDATE school.offline_ocr_confirmations SET fields='{}'::jsonb WHERE id='00000000-0000-0000-0000-00000000f3a1'$$);
