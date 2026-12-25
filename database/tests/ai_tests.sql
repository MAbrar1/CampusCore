-- AI gateway safeguards RLS, grant, append-only and version checks
-- (FAM-17, migrations 040 and 041).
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
 ('00000000-0000-0000-0000-00000000ff01','00000000-0000-0000-0000-00000000ca20','A1','AI Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000ff02','00000000-0000-0000-0000-00000000ca20','A2','AI North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000ff03','00000000-0000-0000-0000-00000000ca21','A1','Other AI School','Asia/Karachi','active');
INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','{"settings":{"killSwitch":false,"monthlyCapMinor":1000,"userMonthlyCapMinor":0,"redactionRules":["Sample Student"]}}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','{}',1,'principal-1'),
 ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','{}',1,'principal-1');

-- Draft, usage, operation and audit rows in branch A1 (tenant ca20), branch A2
-- and the other tenant seed isolation and append-only checks.
INSERT INTO school.ai_drafts
 (tenant_id,branch_id,id,skill,requested_by,provider_id,model,mode,prompt,output,status,created_at)
VALUES
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','00000000-0000-0000-0000-00000000d001','attendance_summary','principal-1','00000000-0000-4000-8000-000000000001','local-rules-v1','local','prompt','draft output','pending','2027-03-10T08:00:00Z'),
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','00000000-0000-0000-0000-00000000d002','attendance_summary','principal-1','00000000-0000-4000-8000-000000000001','local-rules-v1','local','prompt','draft output','pending','2027-03-10T08:00:00Z'),
 ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','00000000-0000-0000-0000-00000000d003','attendance_summary','principal-1','00000000-0000-4000-8000-000000000001','local-rules-v1','local','prompt','draft output','pending','2027-03-10T08:00:00Z');

INSERT INTO school.ai_usage
 (tenant_id,branch_id,id,draft_id,skill,actor_id,provider_id,month,at,input_tokens,output_tokens,cost_minor,private)
VALUES
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','00000000-0000-0000-0000-00000000e001','00000000-0000-0000-0000-00000000d001','attendance_summary','principal-1','00000000-0000-4000-8000-000000000001','2027-03','2027-03-10T08:00:00Z',10,20,5,false),
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','00000000-0000-0000-0000-00000000e002','00000000-0000-0000-0000-00000000d002','attendance_summary','principal-1','00000000-0000-4000-8000-000000000001','2027-03','2027-03-10T08:00:00Z',10,20,5,false),
 ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','00000000-0000-0000-0000-00000000e003','00000000-0000-0000-0000-00000000d003','attendance_summary','principal-1','00000000-0000-4000-8000-000000000001','2027-03','2027-03-10T08:00:00Z',10,20,5,false);

INSERT INTO school.ai_operations (tenant_id,branch_id,operation_id,kind,hash,result_id) VALUES
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','op-ff01','gateway.invoke','h1','00000000-0000-0000-0000-00000000d001'),
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','op-ff02','gateway.invoke','h2','00000000-0000-0000-0000-00000000d002'),
 ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','op-ff03','gateway.invoke','h3','00000000-0000-0000-0000-00000000d003');

INSERT INTO school.ai_audit (tenant_id,branch_id,id,actor,action,detail) VALUES
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','audit-ff01','principal-1','ai.gateway.invoke','draft'),
 ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','audit-ff02','principal-1','ai.gateway.invoke','draft'),
 ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','audit-ff03','principal-1','ai.gateway.invoke','draft');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('ai no tenant context returns 0 state rows', (SELECT count(*) FROM school.ai_state), 0);
SELECT pg_temp.expect_eq('ai no tenant context returns 0 draft rows', (SELECT count(*) FROM school.ai_drafts), 0);
SELECT pg_temp.expect_eq('ai no tenant context returns 0 usage rows', (SELECT count(*) FROM school.ai_usage), 0);
SELECT pg_temp.expect_eq('ai no tenant context returns 0 operation rows', (SELECT count(*) FROM school.ai_operations), 0);
SELECT pg_temp.expect_eq('ai no tenant context returns 0 audit rows', (SELECT count(*) FROM school.ai_audit), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000ca20',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000ff01',false);
SELECT pg_temp.expect_eq('ai branch user sees own branch state only', (SELECT count(*) FROM school.ai_state), 1);
SELECT pg_temp.expect_eq('ai cross-branch row hidden', (SELECT count(*) FROM school.ai_state WHERE branch_id='00000000-0000-0000-0000-00000000ff02'), 0);
SELECT pg_temp.expect_eq('ai cross-tenant row hidden', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca21'), 0);
SELECT pg_temp.expect_eq('ai branch user sees own branch draft only', (SELECT count(*) FROM school.ai_drafts), 1);
SELECT pg_temp.expect_eq('ai cross-branch draft hidden', (SELECT count(*) FROM school.ai_drafts WHERE branch_id='00000000-0000-0000-0000-00000000ff02'), 0);
SELECT pg_temp.expect_eq('ai cross-tenant draft hidden', (SELECT count(*) FROM school.ai_drafts WHERE tenant_id='00000000-0000-0000-0000-00000000ca21'), 0);
SELECT pg_temp.expect_eq('ai branch user sees own branch usage only', (SELECT count(*) FROM school.ai_usage), 1);
SELECT pg_temp.expect_eq('ai branch user sees own branch operation only', (SELECT count(*) FROM school.ai_operations), 1);
SELECT pg_temp.expect_eq('ai branch user sees own branch audit only', (SELECT count(*) FROM school.ai_audit), 1);

SELECT pg_temp.expect_fail('ai forged tenant state insert rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('ai other-branch state insert rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('ai duplicate branch row rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('ai zero version rejected', $$INSERT INTO school.ai_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff01','{}',0,'x')$$);

SELECT pg_temp.expect_fail('ai forged tenant draft insert rejected', $$INSERT INTO school.ai_drafts(tenant_id,branch_id,id,skill,requested_by,provider_id,model,mode,prompt,output) VALUES ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','00000000-0000-0000-0000-00000000d099','attendance_summary','x','00000000-0000-4000-8000-000000000001','m','local','p','o')$$);
SELECT pg_temp.expect_fail('ai other-branch draft insert rejected', $$INSERT INTO school.ai_drafts(tenant_id,branch_id,id,skill,requested_by,provider_id,model,mode,prompt,output) VALUES ('00000000-0000-0000-0000-00000000ca20','00000000-0000-0000-0000-00000000ff02','00000000-0000-0000-0000-00000000d098','attendance_summary','x','00000000-0000-4000-8000-000000000001','m','local','p','o')$$);
SELECT pg_temp.expect_fail('ai forged tenant usage insert rejected', $$INSERT INTO school.ai_usage(tenant_id,branch_id,id,draft_id,skill,actor_id,provider_id,month,at,cost_minor) VALUES ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','00000000-0000-0000-0000-00000000e099','00000000-0000-0000-0000-00000000d003','attendance_summary','x','00000000-0000-4000-8000-000000000001','2027-03',now(),1)$$);
SELECT pg_temp.expect_fail('ai forged tenant operation insert rejected', $$INSERT INTO school.ai_operations(tenant_id,branch_id,operation_id,kind,hash,result_id) VALUES ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','op-forged','gateway.invoke','h','r')$$);
SELECT pg_temp.expect_fail('ai forged tenant audit insert rejected', $$INSERT INTO school.ai_audit(tenant_id,branch_id,id,actor,action,detail) VALUES ('00000000-0000-0000-0000-00000000ca21','00000000-0000-0000-0000-00000000ff03','audit-forged','x','test','x')$$);

UPDATE school.ai_state SET state='{"settings":{"killSwitch":true,"monthlyCapMinor":1000,"userMonthlyCapMinor":0,"redactionRules":[]}}'::jsonb, version=version+1, updated_by='principal-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff01';
SELECT pg_temp.expect_eq('ai runtime updates own row', (SELECT count(*) FROM school.ai_state WHERE version=2 AND updated_by='principal-2'), 1);
UPDATE school.ai_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000ff02';
SELECT pg_temp.expect_eq('ai runtime sees its updated row only', (SELECT count(*) FROM school.ai_state), 1);
SELECT pg_temp.expect_fail('ai runtime state delete denied', $$DELETE FROM school.ai_state$$);

-- Draft review is one conditional update; a reviewed draft cannot change again.
UPDATE school.ai_drafts SET status='approved', reviewed_by='principal-2', reviewed_at=now()
WHERE id='00000000-0000-0000-0000-00000000d001' AND status='pending';
SELECT pg_temp.expect_eq('ai runtime reviews own pending draft', (SELECT count(*) FROM school.ai_drafts WHERE status='approved' AND reviewed_by='principal-2'), 1);
SELECT pg_temp.expect_fail('ai reviewed draft cannot change again', $$UPDATE school.ai_drafts SET status='rejected' WHERE id='00000000-0000-0000-0000-00000000d001'$$);
SELECT pg_temp.expect_fail('ai runtime draft delete denied', $$DELETE FROM school.ai_drafts$$);
SELECT pg_temp.expect_fail('ai runtime usage update denied', $$UPDATE school.ai_usage SET cost_minor=99$$);
SELECT pg_temp.expect_fail('ai runtime usage delete denied', $$DELETE FROM school.ai_usage$$);
SELECT pg_temp.expect_fail('ai runtime operation update denied', $$UPDATE school.ai_operations SET result_id='x'$$);
SELECT pg_temp.expect_fail('ai runtime operation delete denied', $$DELETE FROM school.ai_operations$$);
SELECT pg_temp.expect_fail('ai runtime audit update denied', $$UPDATE school.ai_audit SET detail='x'$$);
SELECT pg_temp.expect_fail('ai runtime audit delete denied', $$DELETE FROM school.ai_audit$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('ai tenant admin sees both tenant branches', (SELECT count(*) FROM school.ai_state), 2);
SELECT pg_temp.expect_eq('ai tenant admin cannot see other tenant', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca21'), 0);
SELECT pg_temp.expect_eq('ai tenant admin sees both tenant drafts', (SELECT count(*) FROM school.ai_drafts), 2);
SELECT pg_temp.expect_eq('ai tenant admin sees both tenant usage rows', (SELECT count(*) FROM school.ai_usage), 2);
SELECT pg_temp.expect_eq('ai tenant admin sees both tenant operation rows', (SELECT count(*) FROM school.ai_operations), 2);
SELECT pg_temp.expect_eq('ai tenant admin sees both tenant audit rows', (SELECT count(*) FROM school.ai_audit), 2);

RESET ROLE;
SELECT pg_temp.expect_eq('ai own update persisted kill switch', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff01' AND version=2 AND state->'settings'->>'killSwitch'='true'), 1);
SELECT pg_temp.expect_eq('ai state document keeps only config keys', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff01' AND NOT (state ? 'drafts') AND NOT (state ? 'usage') AND NOT (state ? 'operations') AND NOT (state ? 'audit')), 1);
SELECT pg_temp.expect_eq('ai other branch row unchanged', (SELECT count(*) FROM school.ai_state WHERE tenant_id='00000000-0000-0000-0000-00000000ca20' AND branch_id='00000000-0000-0000-0000-00000000ff02' AND version=1 AND updated_by='principal-1'), 1);
SELECT pg_temp.expect_fail('ai owner zero version rejected', $$UPDATE school.ai_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000ff01'$$);
SELECT pg_temp.expect_fail('ai owner negative version rejected', $$UPDATE school.ai_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000ff01'$$);
SELECT pg_temp.expect_fail('ai owner usage update refused by trigger', $$UPDATE school.ai_usage SET cost_minor=99$$);
SELECT pg_temp.expect_fail('ai owner operation delete refused by trigger', $$DELETE FROM school.ai_operations$$);
SELECT pg_temp.expect_fail('ai owner audit update refused by trigger', $$UPDATE school.ai_audit SET detail='x'$$);
SELECT pg_temp.expect_fail('ai owner reviewed draft update refused by trigger', $$UPDATE school.ai_drafts SET status='rejected' WHERE id='00000000-0000-0000-0000-00000000d001'$$);
