-- Setup readiness RLS, grant and version checks (T-19, migration 048).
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
 ('00000000-0000-0000-0000-00000000e7a1','00000000-0000-0000-0000-00000000d7a1','S1','Setup Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000e7a2','00000000-0000-0000-0000-00000000d7a1','S2','Setup North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000e7a3','00000000-0000-0000-0000-00000000d7a2','S1','Other Setup School','Asia/Karachi','active');
INSERT INTO school.setup_readiness_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000d7a1','00000000-0000-0000-0000-00000000e7a1','{"steps":{"campus":{"kind":"campus","status":"done"}}}',1,'admin-1'),
 ('00000000-0000-0000-0000-00000000d7a1','00000000-0000-0000-0000-00000000e7a2','{}',1,'admin-1'),
 ('00000000-0000-0000-0000-00000000d7a2','00000000-0000-0000-0000-00000000e7a3','{}',1,'admin-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('setup readiness no tenant context returns 0 rows', (SELECT count(*) FROM school.setup_readiness_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d7a1',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000e7a1',false);
SELECT pg_temp.expect_eq('setup readiness branch user sees own state only', (SELECT count(*) FROM school.setup_readiness_state), 1);
SELECT pg_temp.expect_eq('setup readiness cross-branch row hidden', (SELECT count(*) FROM school.setup_readiness_state WHERE branch_id='00000000-0000-0000-0000-00000000e7a2'), 0);
SELECT pg_temp.expect_eq('setup readiness cross-tenant row hidden', (SELECT count(*) FROM school.setup_readiness_state WHERE tenant_id='00000000-0000-0000-0000-00000000d7a2'), 0);
SELECT pg_temp.expect_fail('setup readiness forged tenant insert rejected', $$INSERT INTO school.setup_readiness_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d7a2','00000000-0000-0000-0000-00000000e7a3','{}',1,'x')$$);
SELECT pg_temp.expect_fail('setup readiness other-branch insert rejected', $$INSERT INTO school.setup_readiness_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d7a1','00000000-0000-0000-0000-00000000e7a2','{}',1,'x')$$);
SELECT pg_temp.expect_fail('setup readiness duplicate branch row rejected', $$INSERT INTO school.setup_readiness_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d7a1','00000000-0000-0000-0000-00000000e7a1','{}',1,'x')$$);
SELECT pg_temp.expect_fail('setup readiness zero version rejected', $$INSERT INTO school.setup_readiness_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000d7a1','00000000-0000-0000-0000-00000000e7a1','{}',0,'x')$$);

UPDATE school.setup_readiness_state SET state='{"steps":{"campus":{"kind":"campus","status":"done"},"classes":{"kind":"classes","status":"done"}}}'::jsonb, version=version+1, updated_by='admin-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000d7a1' AND branch_id='00000000-0000-0000-0000-00000000e7a1';
SELECT pg_temp.expect_eq('setup readiness runtime updates own row with matching version', (SELECT count(*) FROM school.setup_readiness_state WHERE version=2 AND updated_by='admin-2'), 1);
UPDATE school.setup_readiness_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000e7a2';
SELECT pg_temp.expect_eq('setup readiness runtime sees its updated row only', (SELECT count(*) FROM school.setup_readiness_state), 1);
SELECT pg_temp.expect_fail('setup readiness runtime delete denied', $$DELETE FROM school.setup_readiness_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('setup readiness tenant admin sees both tenant branches', (SELECT count(*) FROM school.setup_readiness_state), 2);
SELECT pg_temp.expect_eq('setup readiness tenant admin cannot see other tenant', (SELECT count(*) FROM school.setup_readiness_state WHERE tenant_id='00000000-0000-0000-0000-00000000d7a2'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('setup readiness own update persisted state and version', (SELECT count(*) FROM school.setup_readiness_state WHERE tenant_id='00000000-0000-0000-0000-00000000d7a1' AND branch_id='00000000-0000-0000-0000-00000000e7a1' AND version=2 AND updated_by='admin-2' AND state->'steps'->'classes'->>'status'='done'), 1);
SELECT pg_temp.expect_eq('setup readiness other branch row unchanged', (SELECT count(*) FROM school.setup_readiness_state WHERE tenant_id='00000000-0000-0000-0000-00000000d7a1' AND branch_id='00000000-0000-0000-0000-00000000e7a2' AND version=1 AND updated_by='admin-1'), 1);
SELECT pg_temp.expect_fail('setup readiness owner zero version rejected', $$UPDATE school.setup_readiness_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000e7a1'$$);
SELECT pg_temp.expect_fail('setup readiness owner negative version rejected', $$UPDATE school.setup_readiness_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000e7a1'$$);
UPDATE school.setup_readiness_state
SET state = jsonb_set(state, '{config}', '{"numbering":{"admission":{"pattern":"ADM-{year}-{seq}","nextNumber":7},"receipt":{"pattern":"RCP-{seq}/{year}","nextNumber":42},"voucher":{"pattern":"VCH-{seq}","nextNumber":3}},"lateFee":{"enabled":true,"graceDays":5,"amountMinor":25000,"frequency":"monthly"},"receiptHeader":{"nameLatin":"Al Noor School","nameUrdu":"النور اسکول","address":"Main Road","footer":"Thank you"}}'::jsonb)
WHERE tenant_id='00000000-0000-0000-0000-00000000d7a1' AND branch_id='00000000-0000-0000-0000-00000000e7a1';
SELECT pg_temp.expect_eq('setup readiness config JSONB persists numbering', (SELECT count(*) FROM school.setup_readiness_state WHERE tenant_id='00000000-0000-0000-0000-00000000d7a1' AND branch_id='00000000-0000-0000-0000-00000000e7a1' AND state->'config'->'numbering'->'receipt'->>'pattern'='RCP-{seq}/{year}' AND (state->'config'->'numbering'->'receipt'->>'nextNumber')::int=42), 1);
SELECT pg_temp.expect_eq('setup readiness config JSONB persists late fee and urdu header', (SELECT count(*) FROM school.setup_readiness_state WHERE tenant_id='00000000-0000-0000-0000-00000000d7a1' AND branch_id='00000000-0000-0000-0000-00000000e7a1' AND state->'config'->'lateFee'->>'enabled'='true' AND (state->'config'->'lateFee'->>'amountMinor')::bigint=25000 AND state->'config'->'receiptHeader'->>'nameUrdu'='النور اسکول'), 1);
