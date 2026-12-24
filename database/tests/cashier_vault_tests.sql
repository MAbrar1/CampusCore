-- Executed by tests/run.sh after the core tests. Prints PASS/FAIL per check.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;
RESET ROLE;
INSERT INTO school.tenant_users(id,tenant_id,subject_id,display_name,status) VALUES
 ('00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000a1','cashier-1','Cashier One','active'),
 ('00000000-0000-0000-0000-0000000000f2','00000000-0000-0000-0000-0000000000a1','receiver-1','Receiver One','active');
INSERT INTO school.cash_days(id,tenant_id,branch_id,counter_code,collector_user_id,business_date,opening_float_minor,currency) VALUES
 ('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','C1','00000000-0000-0000-0000-0000000000f1','2026-12-07',500000,'PKR');
SET ROLE cc_api_runtime;
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-0000000000a1',false), set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b1',false), set_config('app.permissions','cash.receive,owner_draw.read,owner_draw.post',false),
       set_config('app.user_id','00000000-0000-0000-0000-0000000000f1',false);
INSERT INTO school.cash_expenses(tenant_id,branch_id,cash_day_id,category_label,amount_minor,currency,entered_by,idempotency_key) VALUES
 ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','Stationery',45000,'PKR','00000000-0000-0000-0000-0000000000f1','x1'),
 ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','Tea',30000,'PKR','00000000-0000-0000-0000-0000000000f1','x2');
SELECT pg_temp.expect_eq('two expenses recorded', (SELECT count(*) FROM school.cash_expenses), 2);
SELECT pg_temp.expect_fail('duplicate expense retry is idempotent-rejected', $$INSERT INTO school.cash_expenses(tenant_id,branch_id,cash_day_id,category_label,amount_minor,currency,entered_by,idempotency_key) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','Tea',30000,'PKR','00000000-0000-0000-0000-0000000000f1','x2')$$);
SELECT pg_temp.expect_fail('expense edit rejected', $$UPDATE school.cash_expenses SET amount_minor=1$$);
SELECT pg_temp.expect_fail('slip arithmetic enforced (wrong total)', $$INSERT INTO school.cash_handovers(tenant_id,branch_id,cash_day_id,slip_no,opening_float_minor,cash_received_minor,expenses_minor,total_minor,currency,closed_by,verification_code_hash,idempotency_key) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','HS-1',500000,4200000,75000,9,'PKR','00000000-0000-0000-0000-0000000000f1','\x01','h1')$$);
-- float 5,000.00 + cash 42,000.00 - expenses 750.00 = 46,250.00
INSERT INTO school.cash_handovers(tenant_id,branch_id,cash_day_id,slip_no,opening_float_minor,cash_received_minor,expenses_minor,total_minor,currency,closed_by,verification_code_hash,idempotency_key) VALUES
 ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','HS-1',500000,4200000,75000,4625000,'PKR','00000000-0000-0000-0000-0000000000f1','\x01','h1');
SELECT pg_temp.expect_eq('day state is closed after slip', (SELECT count(*) FROM school.cash_days WHERE state='closed'), 1);
SELECT pg_temp.expect_fail('second slip for same day rejected', $$INSERT INTO school.cash_handovers(tenant_id,branch_id,cash_day_id,slip_no,opening_float_minor,cash_received_minor,expenses_minor,total_minor,currency,closed_by,verification_code_hash,idempotency_key) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','HS-2',500000,4200000,75000,4625000,'PKR','00000000-0000-0000-0000-0000000000f1','\x01','h2')$$);
SELECT pg_temp.expect_fail('expense after close rejected', $$INSERT INTO school.cash_expenses(tenant_id,branch_id,cash_day_id,category_label,amount_minor,currency,entered_by,idempotency_key) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d1','Tea',100,'PKR','00000000-0000-0000-0000-0000000000f1','x9')$$);
SELECT pg_temp.expect_fail('closer cannot receive own slip', $$INSERT INTO school.cash_handover_receipts(tenant_id,branch_id,handover_id,received_by,approver_user_id,counted_minor,expected_minor,outcome,idempotency_key) SELECT tenant_id,branch_id,id,'00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000f1',4625000,4625000,'accepted','r0' FROM school.cash_handovers$$);
SELECT pg_temp.expect_fail('variance without reason rejected', $$INSERT INTO school.cash_handover_receipts(tenant_id,branch_id,handover_id,received_by,approver_user_id,counted_minor,expected_minor,outcome,idempotency_key) SELECT tenant_id,branch_id,id,'00000000-0000-0000-0000-0000000000f2','00000000-0000-0000-0000-0000000000f2',4500000,4625000,'accepted_with_variance','r1' FROM school.cash_handovers$$);
INSERT INTO school.cash_handover_receipts(tenant_id,branch_id,handover_id,received_by,approver_user_id,counted_minor,expected_minor,outcome,reason,idempotency_key) SELECT tenant_id,branch_id,id,'00000000-0000-0000-0000-0000000000f2','00000000-0000-0000-0000-0000000000f2',4600000,4625000,'accepted_with_variance','Counting error','r2' FROM school.cash_handovers;
SELECT pg_temp.expect_eq('variance computed by database (-25000)', (SELECT variance_minor FROM school.cash_handover_receipts), -25000);
SELECT pg_temp.expect_eq('day marked disputed after variance', (SELECT count(*) FROM school.cash_days WHERE state='disputed'), 1);
SELECT pg_temp.expect_fail('second receipt for same slip rejected', $$INSERT INTO school.cash_handover_receipts(tenant_id,branch_id,handover_id,received_by,approver_user_id,counted_minor,expected_minor,outcome,reason,idempotency_key) SELECT tenant_id,branch_id,id,'00000000-0000-0000-0000-0000000000f2','00000000-0000-0000-0000-0000000000f2',4625000,4625000,'accepted',NULL,'r3' FROM school.cash_handovers$$);
-- receiving needs the explicit permission
SELECT set_config('app.permissions','',false);
SELECT pg_temp.expect_eq('no cash.receive permission sees no receipts', (SELECT count(*) FROM school.cash_handover_receipts), 0);
-- other branch cannot see the day
SELECT set_config('app.permissions','cash.receive',false), set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b2',false);
SELECT pg_temp.expect_eq('other branch sees no cash days', (SELECT count(*) FROM school.cash_days), 0);
-- owner draw
SELECT set_config('app.permissions','owner_draw.read,owner_draw.post',false), set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_fail('owner cannot approve own draw', $$INSERT INTO school.owner_draws(tenant_id,branch_id,owner_user_id,direction,amount_minor,currency,purpose,approved_by,idempotency_key) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000f9','draw',20000000,'PKR','Owner draw','00000000-0000-0000-0000-0000000000f9','od0')$$);
INSERT INTO school.owner_draws(tenant_id,branch_id,owner_user_id,direction,amount_minor,currency,purpose,approved_by,idempotency_key) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000f9','draw',20000000,'PKR','Owner draw','00000000-0000-0000-0000-0000000000f8','od1');
SELECT pg_temp.expect_eq('owner draw posted once', (SELECT count(*) FROM school.owner_draws), 1);
SELECT pg_temp.expect_fail('owner draw cannot be edited', $$UPDATE school.owner_draws SET amount_minor=1$$);
-- private vault
SELECT set_config('app.user_id','00000000-0000-0000-0000-0000000000f9',false);
INSERT INTO private_vault.vault_headers(owner_user_id,wrapped_key_check) VALUES ('00000000-0000-0000-0000-0000000000f9','\x0a');
INSERT INTO private_vault.vault_records(owner_user_id,record_type,ciphertext,nonce,key_version,device_operation_id) VALUES ('00000000-0000-0000-0000-0000000000f9','expense','\xdeadbeef','\x01',1,'00000000-0000-0000-0000-0000000000e9');
SELECT pg_temp.expect_eq('owner reads own vault record', (SELECT count(*) FROM private_vault.vault_records), 1);
SELECT pg_temp.expect_fail('duplicate device operation rejected', $$INSERT INTO private_vault.vault_records(owner_user_id,record_type,ciphertext,nonce,key_version,device_operation_id) VALUES ('00000000-0000-0000-0000-0000000000f9','expense','\x00','\x01',1,'00000000-0000-0000-0000-0000000000e9')$$);
SELECT set_config('app.user_id','00000000-0000-0000-0000-0000000000fa',false), set_config('app.tenant_admin','true',false);
SELECT pg_temp.expect_eq('tenant admin (other user) sees 0 vault records', (SELECT count(*) FROM private_vault.vault_records), 0);
SELECT pg_temp.expect_eq('tenant admin sees 0 vault headers', (SELECT count(*) FROM private_vault.vault_headers), 0);
SELECT pg_temp.expect_fail('other user cannot insert into owner vault', $$INSERT INTO private_vault.vault_records(owner_user_id,record_type,ciphertext,nonce,key_version,device_operation_id) VALUES ('00000000-0000-0000-0000-0000000000f9','note','\x00','\x01',1,'00000000-0000-0000-0000-0000000000e8')$$);
SELECT set_config('app.user_id','',false);
SELECT pg_temp.expect_eq('no user context returns 0 vault rows', (SELECT count(*) FROM private_vault.vault_records), 0);
RESET ROLE;
SET ROLE cc_platform_ro;
SELECT pg_temp.expect_fail('platform read-only role has no vault access', $$SELECT count(*) FROM private_vault.vault_records$$);
RESET ROLE;
SET ROLE cc_platform_rw;
SELECT pg_temp.expect_fail('platform read-write role has no vault access', $$SELECT count(*) FROM private_vault.vault_records$$);
RESET ROLE;
