-- Go-live readiness and parallel-run RLS, grant and version checks
-- (FAM-22, migration 046). Executed by tests/run.sh as superuser after all
-- migrations. Prints PASS/FAIL.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO school.branches(id,tenant_id,branch_code,branch_name,timezone_id,status) VALUES
 ('00000000-0000-0000-0000-00000000f911','00000000-0000-0000-0000-00000000d922','G1','Go-live Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f912','00000000-0000-0000-0000-00000000d922','G2','Go-live North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f913','00000000-0000-0000-0000-00000000d923','G1','Other Go-live School','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000f914','00000000-0000-0000-0000-00000000d922','G3','Go-live South','Asia/Karachi','active');
INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by) VALUES
 ('00000000-0000-0000-0000-00000000d922','00000000-0000-0000-0000-00000000f911','{"gates":[{"key":"data","status":"green"}]}',1,'onboarding-1'),
 ('00000000-0000-0000-0000-00000000d922','00000000-0000-0000-0000-00000000f912','{}',1,'onboarding-1'),
 ('00000000-0000-0000-0000-00000000d923','00000000-0000-0000-0000-00000000f913','{}',1,'onboarding-1');

SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('go-live no tenant context returns 0 rows', (SELECT count(*) FROM school.go_live_state), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d922',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000f911',false);
SELECT pg_temp.expect_eq('go-live branch user sees own branch state only', (SELECT count(*) FROM school.go_live_state), 1);
SELECT pg_temp.expect_eq('go-live branch user reads own row', (SELECT count(*) FROM school.go_live_state WHERE branch_id='00000000-0000-0000-0000-00000000f911'), 1);
SELECT pg_temp.expect_eq('go-live cross-branch row hidden', (SELECT count(*) FROM school.go_live_state WHERE branch_id='00000000-0000-0000-0000-00000000f912'), 0);
SELECT pg_temp.expect_eq('go-live cross-tenant row hidden', (SELECT count(*) FROM school.go_live_state WHERE branch_id='00000000-0000-0000-0000-00000000f913'), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d923',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000f913',false);
SELECT pg_temp.expect_eq('go-live other tenant sees only its own row', (SELECT count(*) FROM school.go_live_state), 1);
SELECT pg_temp.expect_eq('go-live other tenant cannot see first tenant', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000d922'), 0);

SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000d922',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000f911',false);
UPDATE school.go_live_state SET version = version + 1, updated_at = now()
WHERE branch_id='00000000-0000-0000-0000-00000000f911';
SELECT pg_temp.expect_eq('go-live branch user update accepted',
  (SELECT count(*) FROM school.go_live_state WHERE branch_id='00000000-0000-0000-0000-00000000f911' AND version=2), 1);
SELECT pg_temp.expect_fail('go-live forged branch insert refused',
  $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by)
    VALUES ('00000000-0000-0000-0000-00000000d922','00000000-0000-0000-0000-00000000f912','{}',1,'x')$$);
SELECT pg_temp.expect_fail('go-live foreign tenant insert refused',
  $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by)
    VALUES ('00000000-0000-0000-0000-00000000d923','00000000-0000-0000-0000-00000000f913','{}',2,'x')$$);
SELECT pg_temp.expect_fail('go-live duplicate branch refused',
  $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by)
    VALUES ('00000000-0000-0000-0000-00000000d922','00000000-0000-0000-0000-00000000f911','{}',2,'x')$$);
SELECT pg_temp.expect_fail('go-live zero version refused',
  $$INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by)
    VALUES ('00000000-0000-0000-0000-00000000d922','00000000-0000-0000-0000-00000000f914','{}',0,'x')$$);
SELECT set_config('app.tenant_admin','true',false);
SELECT set_config('app.branch_ids','',false);
SELECT pg_temp.expect_eq('go-live tenant admin sees both tenant branches', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000d922'), 2);
SELECT pg_temp.expect_eq('go-live tenant admin cannot see other tenant', (SELECT count(*) FROM school.go_live_state WHERE tenant_id='00000000-0000-0000-0000-00000000d923'), 0);

SELECT set_config('app.tenant_admin','false',false);
SELECT set_config('app.branch_ids','00000000-0000-0000-0000-00000000f914',false);
INSERT INTO school.go_live_state(tenant_id,branch_id,state,version,updated_by)
VALUES ('00000000-0000-0000-0000-00000000d922','00000000-0000-0000-0000-00000000f914','{}',1,'x');
SELECT pg_temp.expect_eq('go-live valid insert for allowed branch accepted',
  (SELECT count(*) FROM school.go_live_state WHERE branch_id='00000000-0000-0000-0000-00000000f914'), 1);
SELECT pg_temp.expect_fail('go-live runtime delete refused',
  $$DELETE FROM school.go_live_state$$);
SELECT pg_temp.expect_fail('go-live runtime truncate refused', $$TRUNCATE school.go_live_state$$);

RESET ROLE;
SELECT pg_temp.expect_eq('go-live delete left rows intact', (SELECT count(*) FROM school.go_live_state), 4);
