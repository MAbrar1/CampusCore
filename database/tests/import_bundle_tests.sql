-- Import undo bundles and student-delete policy checks (Z-01, migration 047).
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
 ('00000000-0000-0000-0000-00000000f941','00000000-0000-0000-0000-00000000d944','IB1','Import Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f942','00000000-0000-0000-0000-00000000d944','IB2','Import North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f943','00000000-0000-0000-0000-00000000d945','IB1','Other Import School','Asia/Karachi','active');
INSERT INTO school.students(id,tenant_id,branch_id,admission_number,legal_name,status) VALUES
 ('00000000-0000-0000-0000-00000000c941','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','IMP-U1','Import Student One','active'),
 ('00000000-0000-0000-0000-00000000c942','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','IMP-U2','Import Student Two','active'),
 ('00000000-0000-0000-0000-00000000c943','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f942','IMP-U3','Import Student Three','active'),
 ('00000000-0000-0000-0000-00000000c944','00000000-0000-0000-0000-00000000d945','00000000-0000-0000-0000-00000000f943','IMP-U4','Import Student Four','active');
INSERT INTO school.import_undo_bundles(id,tenant_id,branch_id,created_by,imported_rows,status) VALUES
 ('00000000-0000-0000-0000-00000000b941','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','onboarding-1',1,'active'),
 ('00000000-0000-0000-0000-00000000b942','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','onboarding-1',1,'active'),
 ('00000000-0000-0000-0000-00000000b943','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f942','onboarding-1',1,'active'),
 ('00000000-0000-0000-0000-00000000b944','00000000-0000-0000-0000-00000000d945','00000000-0000-0000-0000-00000000f943','onboarding-1',1,'active');
INSERT INTO school.import_undo_bundle_students(tenant_id,branch_id,bundle_id,student_id) VALUES
 ('00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','00000000-0000-0000-0000-00000000b941','00000000-0000-0000-0000-00000000c941'),
 ('00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','00000000-0000-0000-0000-00000000b942','00000000-0000-0000-0000-00000000c942'),
 ('00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f942','00000000-0000-0000-0000-00000000b943','00000000-0000-0000-0000-00000000c943'),
 ('00000000-0000-0000-0000-00000000d945','00000000-0000-0000-0000-00000000f943','00000000-0000-0000-0000-00000000b944','00000000-0000-0000-0000-00000000c944');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('import bundles no tenant context returns 0 rows', (SELECT count(*) FROM school.import_undo_bundles), 0);
SELECT pg_temp.expect_eq('import bundle students no tenant context returns 0 rows', (SELECT count(*) FROM school.import_undo_bundle_students), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d944',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000f941',false);
SELECT pg_temp.expect_eq('import branch user sees only own branch bundles', (SELECT count(*) FROM school.import_undo_bundles), 2);
SELECT pg_temp.expect_eq('import branch user sees only own bundle links', (SELECT count(*) FROM school.import_undo_bundle_students), 2);
SELECT pg_temp.expect_eq('import cross-branch bundle hidden', (SELECT count(*) FROM school.import_undo_bundles WHERE id='00000000-0000-0000-0000-00000000b943'), 0);
SELECT pg_temp.expect_eq('import cross-tenant bundle hidden', (SELECT count(*) FROM school.import_undo_bundles WHERE id='00000000-0000-0000-0000-00000000b944'), 0);

WITH u AS (UPDATE school.import_undo_bundles SET imported_rows = imported_rows WHERE id='00000000-0000-0000-0000-00000000b941' RETURNING 1)
SELECT pg_temp.expect_eq('import runtime updates own bundle', (SELECT count(*) FROM u), 1);
WITH b AS (INSERT INTO school.import_undo_bundles(id,tenant_id,branch_id,created_by,imported_rows)
    VALUES ('00000000-0000-0000-0000-00000000b945','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f941','onboarding-1',1) RETURNING 1)
SELECT pg_temp.expect_eq('import runtime inserts own bundle', (SELECT count(*) FROM b), 1);
SELECT pg_temp.expect_fail('import forged branch bundle insert refused',
  $$INSERT INTO school.import_undo_bundles(id,tenant_id,branch_id,created_by,imported_rows)
    VALUES ('00000000-0000-0000-0000-00000000b946','00000000-0000-0000-0000-00000000d944','00000000-0000-0000-0000-00000000f942','x',1)$$);
SELECT pg_temp.expect_fail('import foreign tenant bundle insert refused',
  $$INSERT INTO school.import_undo_bundles(id,tenant_id,branch_id,created_by,imported_rows)
    VALUES ('00000000-0000-0000-0000-00000000b947','00000000-0000-0000-0000-00000000d945','00000000-0000-0000-0000-00000000f943','x',1)$$);
SELECT pg_temp.expect_fail('import runtime bundle delete refused', $$DELETE FROM school.import_undo_bundles$$);
SELECT pg_temp.expect_fail('import runtime bundle student delete refused', $$DELETE FROM school.import_undo_bundle_students$$);

WITH d AS (DELETE FROM school.students WHERE id='00000000-0000-0000-0000-00000000c941' RETURNING 1)
SELECT pg_temp.expect_eq('import student delete without bundle context removes no rows', (SELECT count(*) FROM d), 0);
SELECT set_config('app.import_undo_bundle','00000000-0000-0000-0000-00000000b942',false);
WITH d AS (DELETE FROM school.students WHERE id='00000000-0000-0000-0000-00000000c941' RETURNING 1)
SELECT pg_temp.expect_eq('import student delete with another bundle removes no rows', (SELECT count(*) FROM d), 0);
SELECT set_config('app.import_undo_bundle','00000000-0000-0000-0000-00000000b941',false);
WITH d AS (DELETE FROM school.students WHERE id='00000000-0000-0000-0000-00000000c941' RETURNING 1)
SELECT pg_temp.expect_eq('import student delete with active bundle removes row', (SELECT count(*) FROM d), 1);
WITH u AS (UPDATE school.import_undo_bundles SET status='undone', undone_by='tester', undone_at=now()
    WHERE id='00000000-0000-0000-0000-00000000b941' RETURNING 1)
SELECT pg_temp.expect_eq('import bundle marked undone', (SELECT count(*) FROM u), 1);
SELECT set_config('app.import_undo_bundle','00000000-0000-0000-0000-00000000b941',false);
WITH d AS (DELETE FROM school.students WHERE id='00000000-0000-0000-0000-00000000c942' RETURNING 1)
SELECT pg_temp.expect_eq('import student delete with undone bundle removes no rows', (SELECT count(*) FROM d), 0);
SELECT set_config('app.import_undo_bundle','00000000-0000-0000-0000-00000000b942',false);
WITH d AS (DELETE FROM school.students WHERE id='00000000-0000-0000-0000-00000000c942' RETURNING 1)
SELECT pg_temp.expect_eq('import student delete with second active bundle removes row', (SELECT count(*) FROM d), 1);

RESET ROLE;
SELECT pg_temp.expect_eq('import bundles remain as audit rows after undo', (SELECT count(*) FROM school.import_undo_bundles), 5);
SELECT pg_temp.expect_eq('import bundle links remain as audit rows after undo', (SELECT count(*) FROM school.import_undo_bundle_students), 4);
SELECT pg_temp.expect_eq('import only bundle students were deleted', (SELECT count(*) FROM school.students WHERE tenant_id='00000000-0000-0000-0000-00000000d944'), 1);
