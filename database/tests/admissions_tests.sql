-- Admissions pipeline RLS, append-only and grant checks (FAM-01, migration 024).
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
 ('00000000-0000-0000-0000-00000000b101','00000000-0000-0000-0000-00000000a101','A1','Admissions Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000b102','00000000-0000-0000-0000-00000000a101','A2','Admissions North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000b103','00000000-0000-0000-0000-00000000a102','A1','Other School','Asia/Karachi','active');
INSERT INTO school.admission_families(id,tenant_id,branch_id,name,phone_e164,created_by) VALUES
 ('00000000-0000-0000-0000-00000000f101','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','Family One','+923001110001','desk-1'),
 ('00000000-0000-0000-0000-00000000f102','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b102','Family Two','+923001110002','desk-1'),
 ('00000000-0000-0000-0000-00000000f103','00000000-0000-0000-0000-00000000a102','00000000-0000-0000-0000-00000000b103','Family Other','+923001110003','desk-1');
INSERT INTO school.admission_enquiries(id,reference,tenant_id,branch_id,child_name,guardian_name,guardian_phone_e164,source,owner_user_id,class_label,stage,created_by,family_id) VALUES
 ('00000000-0000-0000-0000-00000000e101','ADM-A1','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','Child Main','Family One','+923001110001','walk_in','desk-1','Grade 7','enquiry','desk-1','00000000-0000-0000-0000-00000000f101'),
 ('00000000-0000-0000-0000-00000000e102','ADM-A2','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b102','Child North','Family Two','+923001110002','phone','desk-1','Grade 4','test','desk-1','00000000-0000-0000-0000-00000000f102'),
 ('00000000-0000-0000-0000-00000000e103','ADM-A3','00000000-0000-0000-0000-00000000a102','00000000-0000-0000-0000-00000000b103','Child Other','Family Other','+923001110003','web','desk-1','Grade 7','enquiry','desk-1','00000000-0000-0000-0000-00000000f103');
INSERT INTO school.admission_stage_events(id,tenant_id,branch_id,enquiry_id,from_stage,to_stage,reason,actor_user_id) VALUES
 ('00000000-0000-0000-0000-00000000d101','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','00000000-0000-0000-0000-00000000e101','enquiry','test','booked','desk-1');
INSERT INTO school.admission_scores(id,tenant_id,branch_id,enquiry_id,kind,score_x100,entered_by,operation_id) VALUES
 ('00000000-0000-0000-0000-00000000c101','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','00000000-0000-0000-0000-00000000e101','test',8500,'tester-1','op-sql-1');
INSERT INTO school.admission_pack_configs(tenant_id,branch_id,class_label,form_price_minor,books) VALUES
 ('00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','Grade 7',50000,'[{"name":"Maths","quantity":1}]');
INSERT INTO school.admission_rules_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','{"cap":1}',1,'officer-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('admissions no tenant context returns 0 enquiries', (SELECT count(*) FROM school.admission_enquiries), 0);
SELECT pg_temp.expect_eq('admissions no tenant context returns 0 families', (SELECT count(*) FROM school.admission_families), 0);
SELECT pg_temp.expect_eq('admissions no tenant context returns 0 stage events', (SELECT count(*) FROM school.admission_stage_events), 0);
SELECT pg_temp.expect_eq('admissions no tenant context returns 0 scores', (SELECT count(*) FROM school.admission_scores), 0);
SELECT pg_temp.expect_eq('admissions no tenant context returns 0 pack configs', (SELECT count(*) FROM school.admission_pack_configs), 0);
SELECT pg_temp.expect_eq('admissions rules no tenant context returns 0 state rows', (SELECT count(*) FROM school.admission_rules_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000a101',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000b101',false);
SELECT pg_temp.expect_eq('admissions branch user sees one branch enquiry', (SELECT count(*) FROM school.admission_enquiries), 1);
SELECT pg_temp.expect_eq('admissions branch user sees own family only', (SELECT count(*) FROM school.admission_families), 1);
SELECT pg_temp.expect_eq('admissions cross-tenant enquiry hidden', (SELECT count(*) FROM school.admission_enquiries WHERE tenant_id='00000000-0000-0000-0000-00000000a101' AND branch_id='00000000-0000-0000-0000-00000000b102'), 0);
SELECT pg_temp.expect_eq('admissions cross-branch family hidden', (SELECT count(*) FROM school.admission_families WHERE id='00000000-0000-0000-0000-00000000f102'), 0);
SELECT pg_temp.expect_eq('admissions branch user sees pack config', (SELECT count(*) FROM school.admission_pack_configs), 1);
SELECT pg_temp.expect_eq('admissions branch user sees score', (SELECT count(*) FROM school.admission_scores), 1);
SELECT pg_temp.expect_eq('admissions rules branch user sees own state', (SELECT count(*) FROM school.admission_rules_state), 1);
SELECT pg_temp.expect_eq('admissions rules cross-tenant state hidden', (SELECT count(*) FROM school.admission_rules_state WHERE tenant_id='00000000-0000-0000-0000-00000000a102'), 0);

SELECT pg_temp.expect_fail('admissions forged tenant insert rejected', $$INSERT INTO school.admission_enquiries(id,reference,tenant_id,branch_id,child_name,guardian_name,guardian_phone_e164,source,owner_user_id,class_label,created_by) VALUES ('00000000-0000-0000-0000-00000000e199','ADM-X','00000000-0000-0000-0000-00000000a102','00000000-0000-0000-0000-00000000b103','Forged','X','+923009990001','walk_in','desk-1','Grade 1','desk-1')$$);
SELECT pg_temp.expect_fail('admissions other branch insert rejected', $$INSERT INTO school.admission_enquiries(id,reference,tenant_id,branch_id,child_name,guardian_name,guardian_phone_e164,source,owner_user_id,class_label,created_by) VALUES ('00000000-0000-0000-0000-00000000e198','ADM-Y','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b102','Wrong branch','X','+923009990002','walk_in','desk-1','Grade 1','desk-1')$$);
SELECT pg_temp.expect_fail('admissions stage event update denied to runtime', $$UPDATE school.admission_stage_events SET reason='changed'$$);
SELECT pg_temp.expect_fail('admissions score update denied to runtime', $$UPDATE school.admission_scores SET score_x100=1$$);
SELECT pg_temp.expect_fail('admissions family update denied to runtime', $$UPDATE school.admission_families SET name='changed'$$);
SELECT pg_temp.expect_fail('admissions enquiry delete denied to runtime', $$DELETE FROM school.admission_enquiries$$);
SELECT pg_temp.expect_fail('admissions rules forged tenant insert rejected', $$INSERT INTO school.admission_rules_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a102','00000000-0000-0000-0000-00000000b103','{}',1,'x')$$);
SELECT pg_temp.expect_fail('admissions rules other branch insert rejected', $$INSERT INTO school.admission_rules_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b102','{}',1,'x')$$);
SELECT pg_temp.expect_fail('admissions rules delete denied to runtime', $$DELETE FROM school.admission_rules_state$$);

RESET ROLE;
SELECT pg_temp.expect_fail('admissions stage events are append-only for owner', $$UPDATE school.admission_stage_events SET reason='changed'$$);
SELECT pg_temp.expect_fail('admissions scores are append-only for owner', $$DELETE FROM school.admission_scores$$);
SELECT pg_temp.expect_fail('admissions families cannot be deleted', $$DELETE FROM school.admission_families$$);
SELECT pg_temp.expect_fail('admissions duplicate operation id rejected', $$INSERT INTO school.admission_scores(id,tenant_id,branch_id,enquiry_id,kind,score_x100,entered_by,operation_id) VALUES ('00000000-0000-0000-0000-00000000c102','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','00000000-0000-0000-0000-00000000e101','test',1000,'tester-2','op-sql-1')$$);
SELECT pg_temp.expect_fail('admissions bad phone rejected', $$INSERT INTO school.admission_enquiries(id,reference,tenant_id,branch_id,child_name,guardian_name,guardian_phone_e164,source,owner_user_id,class_label,created_by) VALUES ('00000000-0000-0000-0000-00000000e197','ADM-Z','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','Bad phone','X','12345','walk_in','desk-1','Grade 1','desk-1')$$);
SELECT pg_temp.expect_fail('admissions wrong stage rejected', $$INSERT INTO school.admission_enquiries(id,reference,tenant_id,branch_id,child_name,guardian_name,guardian_phone_e164,source,owner_user_id,class_label,stage,created_by) VALUES ('00000000-0000-0000-0000-00000000e196','ADM-W','00000000-0000-0000-0000-00000000a101','00000000-0000-0000-0000-00000000b101','Bad stage','X','+923009990003','walk_in','desk-1','Grade 1','unknown','desk-1')$$);
