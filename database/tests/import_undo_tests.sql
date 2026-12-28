-- Import undo bundle RLS, grant and shape checks (Z-01, migration 047).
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
 ('00000000-0000-0000-0000-000000d14f01','00000000-0000-0000-0000-000000d14e01','I1','Import Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-000000d14f02','00000000-0000-0000-0000-000000d14e01','I2','Import North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-000000d14f03','00000000-0000-0000-0000-000000d14e02','I1','Other Import School','Asia/Karachi','active');
INSERT INTO school.students(tenant_id,branch_id,admission_number,legal_name,status) VALUES
 ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','IU-1','Import One','active'),
 ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','IU-2','Import Two','active'),
 ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f02','IU-3','Import Three','active');
INSERT INTO school.import_undo_bundles(tenant_id,branch_id,id,admissions,created_by) VALUES
 ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','00000000-0000-0000-0000-000000d14001','["IU-1","IU-2"]','registrar-1'),
 ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f02','00000000-0000-0000-0000-000000d14002','["IU-3"]','registrar-1'),
 ('00000000-0000-0000-0000-000000d14e02','00000000-0000-0000-0000-000000d14f03','00000000-0000-0000-0000-000000d14003','["OTHER-1"]','registrar-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('import undo no tenant context returns 0 rows', (SELECT count(*) FROM school.import_undo_bundles), 0);
SELECT pg_temp.expect_fail('import undo scoped delete rejects missing tenant context', $$SELECT school.import_undo_remove_students('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','["IU-2"]'::jsonb)$$);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-000000d14e01',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-000000d14f01',false);
SELECT pg_temp.expect_eq('import undo branch user sees own bundle only', (SELECT count(*) FROM school.import_undo_bundles), 1);
SELECT pg_temp.expect_eq('import undo cross-branch bundle hidden', (SELECT count(*) FROM school.import_undo_bundles WHERE branch_id='00000000-0000-0000-0000-000000d14f02'), 0);
SELECT pg_temp.expect_eq('import undo cross-tenant bundle hidden', (SELECT count(*) FROM school.import_undo_bundles WHERE tenant_id='00000000-0000-0000-0000-000000d14e02'), 0);
SELECT set_config('app.branch_ids','',false);
SELECT pg_temp.expect_fail('import undo scoped delete rejects empty branch context', $$SELECT school.import_undo_remove_students('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','["IU-2"]'::jsonb)$$);
SELECT set_config('app.branch_ids','00000000-0000-0000-0000-000000d14f01',false);
SELECT pg_temp.expect_eq('import undo rejected delete kept student', (SELECT count(*) FROM school.students WHERE admission_number='IU-2'), 1);
SELECT pg_temp.expect_eq('import undo scoped delete removes own student', school.import_undo_remove_students('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','["IU-1"]'::jsonb), 1);
SELECT pg_temp.expect_fail('import undo scoped delete rejects other tenant', $$SELECT school.import_undo_remove_students('00000000-0000-0000-0000-000000d14e02','00000000-0000-0000-0000-000000d14f03','["OTHER-1"]'::jsonb)$$);
SELECT pg_temp.expect_fail('import undo scoped delete rejects other branch', $$SELECT school.import_undo_remove_students('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f02','["IU-3"]'::jsonb)$$);

INSERT INTO school.import_undo_bundles(tenant_id,branch_id,id,admissions,created_by)
VALUES ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','00000000-0000-0000-0000-000000d14004','["IU-4"]','registrar-2');
SELECT pg_temp.expect_eq('import undo runtime insert own bundle persisted', (SELECT count(*) FROM school.import_undo_bundles WHERE id='00000000-0000-0000-0000-000000d14004'), 1);

SELECT pg_temp.expect_fail('import undo forged tenant insert rejected', $$INSERT INTO school.import_undo_bundles(tenant_id,branch_id,id,admissions,created_by) VALUES ('00000000-0000-0000-0000-000000d14e02','00000000-0000-0000-0000-000000d14f03','00000000-0000-0000-0000-000000d14005','[]','x')$$);
SELECT pg_temp.expect_fail('import undo other-branch insert rejected', $$INSERT INTO school.import_undo_bundles(tenant_id,branch_id,id,admissions,created_by) VALUES ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f02','00000000-0000-0000-0000-000000d14006','[]','x')$$);
SELECT pg_temp.expect_fail('import undo duplicate bundle id rejected', $$INSERT INTO school.import_undo_bundles(tenant_id,branch_id,id,admissions,created_by) VALUES ('00000000-0000-0000-0000-000000d14e01','00000000-0000-0000-0000-000000d14f01','00000000-0000-0000-0000-000000d14001','[]','x')$$);
SELECT pg_temp.expect_fail('import undo non-array admissions rejected', $$UPDATE school.import_undo_bundles SET admissions='{"a":1}'::jsonb WHERE id='00000000-0000-0000-0000-000000d14001'$$);

UPDATE school.import_undo_bundles SET undone_at=now(), undone_by='registrar-2' WHERE id='00000000-0000-0000-0000-000000d14001';
SELECT pg_temp.expect_eq('import undo runtime marks own bundle undone', (SELECT count(*) FROM school.import_undo_bundles WHERE id='00000000-0000-0000-0000-000000d14001' AND undone_at IS NOT NULL AND undone_by='registrar-2'), 1);
UPDATE school.import_undo_bundles SET undone_at=now() WHERE id='00000000-0000-0000-0000-000000d14002';
SELECT pg_temp.expect_fail('import undo runtime delete denied', $$DELETE FROM school.import_undo_bundles$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('import undo tenant admin sees both tenant branches', (SELECT count(*) FROM school.import_undo_bundles), 3);
SELECT pg_temp.expect_eq('import undo tenant admin cannot see other tenant', (SELECT count(*) FROM school.import_undo_bundles WHERE tenant_id='00000000-0000-0000-0000-000000d14e02'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('import undo other-branch bundle untouched', (SELECT count(*) FROM school.import_undo_bundles WHERE id='00000000-0000-0000-0000-000000d14002' AND undone_at IS NULL), 1);
