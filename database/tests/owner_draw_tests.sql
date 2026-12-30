-- Owner draw request guards, permissions, RLS and append-only checks
-- (FAM-24: PF-07, migration 050). Runs after all migrations as superuser.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO school.branches(id,tenant_id,branch_code,branch_name,timezone_id,status) VALUES
 ('00000000-0000-0000-0000-00000000d0a1','00000000-0000-0000-0000-00000000e0a1','OD1','Owner Draw Main','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000d0a2','00000000-0000-0000-0000-00000000e0a1','OD2','Owner Draw North','Asia/Karachi','active'),
 ('00000000-0000-0000-0000-00000000d0a3','00000000-0000-0000-0000-00000000e0a2','OD1','Other Owner Draw School','Asia/Karachi','active');

SET ROLE cc_api_runtime;
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000e0a1',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-00000000d0a1',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.permissions','owner_draw.read,owner_draw.post',false);

INSERT INTO school.owner_draw_requests
 (id,tenant_id,branch_id,owner_user_id,requested_by,direction,amount_minor,currency,purpose,vault_ref)
VALUES ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-00000000e0a1','00000000-0000-0000-0000-00000000d0a1','00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000f1','draw',20000000,'PKR','Owner draw','00000000-0000-0000-0000-0000000000b1');
SELECT pg_temp.expect_eq('owner draw request inserted pending', (SELECT count(*) FROM school.owner_draw_requests WHERE status='pending'), 1);

SELECT pg_temp.expect_fail('owner draw request cannot be approved by owner', $$UPDATE school.owner_draw_requests SET status='approved', approved_by='00000000-0000-0000-0000-0000000000f1', decided_at=now(), revision=revision+1 WHERE id='00000000-0000-0000-0000-0000000000c1'$$);
SELECT pg_temp.expect_fail('owner draw request cannot skip to pending-less state', $$UPDATE school.owner_draw_requests SET status='pending', revision=revision+1 WHERE id='00000000-0000-0000-0000-0000000000c1'$$);
SELECT pg_temp.expect_fail('owner draw request payload is immutable', $$UPDATE school.owner_draw_requests SET purpose='Changed', revision=revision+1 WHERE id='00000000-0000-0000-0000-0000000000c1'$$);
SELECT pg_temp.expect_fail('owner draw request revision must increase', $$UPDATE school.owner_draw_requests SET status='approved', approved_by='00000000-0000-0000-0000-0000000000f2', decided_at=now() WHERE id='00000000-0000-0000-0000-0000000000c1'$$);
UPDATE school.owner_draw_requests SET status='approved', approved_by='00000000-0000-0000-0000-0000000000f2', decided_at=now(), revision=revision+1
WHERE tenant_id='00000000-0000-0000-0000-00000000e0a1' AND branch_id='00000000-0000-0000-0000-00000000d0a1' AND id='00000000-0000-0000-0000-0000000000c1';
SELECT pg_temp.expect_eq('owner draw request approved once', (SELECT count(*) FROM school.owner_draw_requests WHERE status='approved' AND approved_by='00000000-0000-0000-0000-0000000000f2'), 1);
SELECT pg_temp.expect_fail('approved owner draw request is terminal', $$UPDATE school.owner_draw_requests SET status='rejected', revision=revision+1 WHERE id='00000000-0000-0000-0000-0000000000c1'$$);
SELECT pg_temp.expect_fail('owner draw request cannot be deleted', $$DELETE FROM school.owner_draw_requests WHERE id='00000000-0000-0000-0000-0000000000c1'$$);

INSERT INTO school.owner_draw_operations(tenant_id,branch_id,operation_id,kind,hash,result) VALUES
 ('00000000-0000-0000-0000-00000000e0a1','00000000-0000-0000-0000-00000000d0a1','op-od-1','ownerdraw.create','h1','{}');
SELECT pg_temp.expect_eq('owner draw operation saved once', (SELECT count(*) FROM school.owner_draw_operations), 1);
SELECT pg_temp.expect_fail('duplicate owner draw operation rejected', $$INSERT INTO school.owner_draw_operations(tenant_id,branch_id,operation_id,kind,hash,result) VALUES ('00000000-0000-0000-0000-00000000e0a1','00000000-0000-0000-0000-00000000d0a1','op-od-1','ownerdraw.create','h2','{}')$$);
SELECT pg_temp.expect_fail('owner draw operation cannot be edited', $$UPDATE school.owner_draw_operations SET kind='changed' WHERE operation_id='op-od-1'$$);
SELECT pg_temp.expect_fail('owner draw operation cannot be deleted', $$DELETE FROM school.owner_draw_operations WHERE operation_id='op-od-1'$$);

-- School owner_draws already exist from migration 002. Check the bridge row and tenant scope.
INSERT INTO school.owner_draws(tenant_id,branch_id,owner_user_id,direction,amount_minor,currency,purpose,approved_by,vault_ref,idempotency_key)
VALUES ('00000000-0000-0000-0000-00000000e0a1','00000000-0000-0000-0000-00000000d0a1','00000000-0000-0000-0000-0000000000f1','draw',20000000,'PKR','Owner draw','00000000-0000-0000-0000-0000000000f2','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1');
SELECT pg_temp.expect_eq('owner draw visible in its branch', (SELECT count(*) FROM school.owner_draws), 1);
SELECT pg_temp.expect_fail('owner draw cannot be approved by the owner', $$INSERT INTO school.owner_draws(tenant_id,branch_id,owner_user_id,direction,amount_minor,currency,purpose,approved_by,vault_ref,idempotency_key) VALUES ('00000000-0000-0000-0000-00000000e0a1','00000000-0000-0000-0000-00000000d0a1','00000000-0000-0000-0000-0000000000f1','draw',100,'PKR','Bad','00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000b2','od-bad')$$);
SELECT pg_temp.expect_fail('owner draw cannot be edited', $$UPDATE school.owner_draws SET amount_minor=1$$);

-- A user without owner_draw permissions sees no requests or draws.
SELECT set_config('app.permissions','',false);
SELECT pg_temp.expect_eq('no owner draw permission sees 0 requests', (SELECT count(*) FROM school.owner_draw_requests), 0);
SELECT set_config('app.permissions','owner_draw.read,owner_draw.post',false);
SELECT pg_temp.expect_eq('permission sees requests again', (SELECT count(*) FROM school.owner_draw_requests), 1);

-- Other branch and other tenant isolation.
SELECT set_config('app.branch_ids','00000000-0000-0000-0000-00000000d0a2',false);
SELECT pg_temp.expect_eq('other branch sees 0 requests', (SELECT count(*) FROM school.owner_draw_requests), 0);
SELECT pg_temp.expect_fail('other branch cannot insert request', $$INSERT INTO school.owner_draw_requests(id,tenant_id,branch_id,owner_user_id,requested_by,direction,amount_minor,currency,purpose,vault_ref) VALUES ('00000000-0000-0000-0000-0000000000c2','00000000-0000-0000-0000-00000000e0a1','00000000-0000-0000-0000-00000000d0a1','00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000f1','draw',1,'PKR','x','00000000-0000-0000-0000-0000000000b2')$$);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-00000000e0a2',false), set_config('app.branch_ids','00000000-0000-0000-0000-00000000d0a3',false);
SELECT pg_temp.expect_eq('other tenant sees 0 requests', (SELECT count(*) FROM school.owner_draw_requests), 0);
SELECT pg_temp.expect_eq('other tenant sees 0 operations', (SELECT count(*) FROM school.owner_draw_operations), 0);

SELECT set_config('app.tenant_admin','true',false), set_config('app.tenant_id','00000000-0000-0000-0000-00000000e0a1',false);
SELECT pg_temp.expect_eq('tenant admin sees both branches requests', (SELECT count(*) FROM school.owner_draw_requests), 1);
SELECT pg_temp.expect_eq('tenant admin cannot see other tenant', (SELECT count(*) FROM school.owner_draw_requests WHERE tenant_id='00000000-0000-0000-0000-00000000e0a2'), 0);

RESET ROLE;
SELECT pg_temp.expect_eq('approved request persisted', (SELECT count(*) FROM school.owner_draw_requests WHERE id='00000000-0000-0000-0000-0000000000c1' AND status='approved' AND revision=2), 1);
