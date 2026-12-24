-- Consent registry and governance RLS, grant and version checks (FAM-14, migration 037).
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
 ('00000000-0000-0000-0000-00000000fc01','00000000-0000-0000-0000-00000000c916','C1','Consent Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fc02','00000000-0000-0000-0000-00000000c916','C2','Consent North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000fc03','00000000-0000-0000-0000-00000000c917','C1','Other Consent School','Asia/Karachi','active');
INSERT INTO school.consent_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000c916','00000000-0000-0000-0000-00000000fc01','{"consents":[{"id":"c1","decision":"granted"}],"operations":{}}',1,'consent-1'),
 ('00000000-0000-0000-0000-00000000c916','00000000-0000-0000-0000-00000000fc02','{}',1,'consent-1'),
 ('00000000-0000-0000-0000-00000000c917','00000000-0000-0000-0000-00000000fc03','{}',1,'consent-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('consent no tenant context returns 0 state rows', (SELECT count(*) FROM school.consent_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000c916',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000fc01',false);
SELECT pg_temp.expect_eq('consent branch user sees own branch state only', (SELECT count(*) FROM school.consent_state), 1);
SELECT pg_temp.expect_eq('consent cross-branch row hidden', (SELECT count(*) FROM school.consent_state WHERE branch_id='00000000-0000-0000-0000-00000000fc02'), 0);
SELECT pg_temp.expect_eq('consent cross-tenant row hidden', (SELECT count(*) FROM school.consent_state WHERE tenant_id='00000000-0000-0000-0000-00000000c917'), 0);

SELECT pg_temp.expect_fail('consent forged tenant insert rejected', $$INSERT INTO school.consent_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c917','00000000-0000-0000-0000-00000000fc03','{}',1,'x')$$);
SELECT pg_temp.expect_fail('consent other-branch insert rejected', $$INSERT INTO school.consent_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c916','00000000-0000-0000-0000-00000000fc02','{}',1,'x')$$);
SELECT pg_temp.expect_fail('consent duplicate branch row rejected', $$INSERT INTO school.consent_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c916','00000000-0000-0000-0000-00000000fc01','{}',1,'x')$$);
SELECT pg_temp.expect_fail('consent zero version rejected', $$INSERT INTO school.consent_state(tenant_id,branch_id,state,version,updated_by) VALUES ('00000000-0000-0000-0000-00000000c916','00000000-0000-0000-0000-00000000fc01','{}',0,'x')$$);

UPDATE school.consent_state SET state='{"consents":[{"id":"c1","decision":"granted"},{"id":"c2","decision":"withdrawn"}],"operations":{}}'::jsonb, version=version+1, updated_by='consent-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000c916' AND branch_id='00000000-0000-0000-0000-00000000fc01';
SELECT pg_temp.expect_eq('consent runtime updates own row', (SELECT count(*) FROM school.consent_state WHERE version=2 AND updated_by='consent-2'), 1);
UPDATE school.consent_state SET state='{"tampered":true}'::jsonb WHERE branch_id='00000000-0000-0000-0000-00000000fc02';
SELECT pg_temp.expect_eq('consent runtime sees its updated row only', (SELECT count(*) FROM school.consent_state), 1);
SELECT pg_temp.expect_fail('consent runtime delete denied', $$DELETE FROM school.consent_state$$);

SELECT set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('consent tenant admin sees both tenant branches', (SELECT count(*) FROM school.consent_state), 2);
SELECT pg_temp.expect_eq('consent tenant admin cannot see other tenant', (SELECT count(*) FROM school.consent_state WHERE tenant_id='00000000-0000-0000-0000-00000000c917'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('consent own update persisted append-only records', (SELECT count(*) FROM school.consent_state WHERE tenant_id='00000000-0000-0000-0000-00000000c916' AND branch_id='00000000-0000-0000-0000-00000000fc01' AND version=2 AND state->'consents'->1->>'decision'='withdrawn'), 1);
SELECT pg_temp.expect_eq('consent other branch row unchanged', (SELECT count(*) FROM school.consent_state WHERE tenant_id='00000000-0000-0000-0000-00000000c916' AND branch_id='00000000-0000-0000-0000-00000000fc02' AND version=1 AND updated_by='consent-1'), 1);
SELECT pg_temp.expect_fail('consent owner zero version rejected', $$UPDATE school.consent_state SET version=0 WHERE branch_id='00000000-0000-0000-0000-00000000fc01'$$);
SELECT pg_temp.expect_fail('consent owner negative version rejected', $$UPDATE school.consent_state SET version=-1 WHERE branch_id='00000000-0000-0000-0000-00000000fc01'$$);
