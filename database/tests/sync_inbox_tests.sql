-- SYN-02 durable sync inbox invariants. Executed by tests/run.sh as superuser after all
-- migrations. Prints PASS/FAIL per check.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO school.branches(id,tenant_id,branch_code,branch_name,timezone_id,status) VALUES
 ('00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000a1','B9','Sync','Asia/Karachi','active')
ON CONFLICT DO NOTHING;

INSERT INTO school.sync_inbox
  (tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id,
   entity_type, entity_id, operation_type, payload_sha256, disposition, revision, commit_index)
VALUES
  ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000e1',
   '00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000d1',1,'subject-1',
   'finance_ledger','entry-1','append','\x0000000000000000000000000000000000000000000000000000000000000000',
   'ACCEPTED',1,1);

-- The operation id is the idempotency key: a second row is impossible.
SELECT pg_temp.expect_fail('duplicate operation id rejected', $$INSERT INTO school.sync_inbox
  (tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id, entity_type, entity_id,
   operation_type, payload_sha256, disposition, revision, commit_index)
  VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000e1',
   '00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000d1',2,'subject-1',
   'finance_ledger','entry-1','append','\x00','ACCEPTED',1,2)$$);
-- One accepted row owns a device sequence.
SELECT pg_temp.expect_fail('duplicate device sequence rejected', $$INSERT INTO school.sync_inbox
  (tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id, entity_type, entity_id,
   operation_type, payload_sha256, disposition, revision, commit_index)
  VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000e2',
   '00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000d1',1,'subject-1',
   'finance_ledger','entry-2','append','\x00','ACCEPTED',1,2)$$);
-- A retry is never a stored outcome.
SELECT pg_temp.expect_fail('RETRY cannot be stored', $$INSERT INTO school.sync_inbox
  (tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id, entity_type, entity_id,
   operation_type, payload_sha256, disposition, revision, commit_index)
  VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000e3',
   '00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000d1',0,'subject-1',
   'finance_ledger','entry-3','append','\x00','RETRY',0,0)$$);
-- Evidence is append-only.
SELECT pg_temp.expect_fail('inbox edit rejected', $$UPDATE school.sync_inbox SET disposition = 'REJECTED'$$);
SELECT pg_temp.expect_fail('inbox delete rejected', $$DELETE FROM school.sync_inbox$$);

-- Tenant isolation and branch scope for the runtime role.
SET ROLE cc_api_runtime;
SELECT pg_temp.expect_eq('no tenant context returns 0 rows', (SELECT count(*) FROM school.sync_inbox), 0);
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-0000000000a1',false), set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('tenant reads its own inbox', (SELECT count(*) FROM school.sync_inbox), 1);
SELECT pg_temp.expect_eq('cross-tenant inbox read blocked', (SELECT count(*) FROM school.sync_inbox WHERE tenant_id = '00000000-0000-0000-0000-0000000000a2'), 0);
SELECT pg_temp.expect_fail('cross-tenant inbox insert rejected', $$INSERT INTO school.sync_inbox
  (tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id, entity_type, entity_id,
   operation_type, payload_sha256, disposition, revision, commit_index)
  VALUES ('00000000-0000-0000-0000-0000000000a2','00000000-0000-0000-0000-0000000000e4',
   '00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000d1',3,'subject-1',
   'finance_ledger','entry-4','append','\x00','ACCEPTED',1,3)$$);
SELECT set_config('app.tenant_admin','false','false'::bool), set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b2',false);
SELECT pg_temp.expect_eq('other branch cannot read the inbox row', (SELECT count(*) FROM school.sync_inbox), 0);
SELECT set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b9',false);
SELECT pg_temp.expect_eq('own branch reads the inbox row', (SELECT count(*) FROM school.sync_inbox), 1);
RESET ROLE;
