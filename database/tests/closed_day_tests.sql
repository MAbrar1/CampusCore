-- Executed by tests/run.sh after all migrations. Prints PASS/FAIL per check.
-- Migration 007: a closed cash day refuses a back-dated receipt, an open day or a
-- day with no close accepts it, and a reversal may always post.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

-- Fixtures from tenant_platform_tests.sql: tenant a1, branch b1, student c1.
RESET ROLE;
-- One open day and one closed day, each on its own business date.
INSERT INTO school.cash_days(id,tenant_id,branch_id,counter_code,collector_user_id,business_date,opening_float_minor,currency,state) VALUES
 ('00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','C2','00000000-0000-0000-0000-0000000000f1','2026-12-10',0,'PKR','open'),
 ('00000000-0000-0000-0000-0000000000d3','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','C3','00000000-0000-0000-0000-0000000000f1','2026-12-11',0,'PKR','open');
INSERT INTO school.cash_handovers(tenant_id,branch_id,cash_day_id,slip_no,opening_float_minor,cash_received_minor,expenses_minor,total_minor,currency,closed_by,verification_code_hash,idempotency_key) VALUES
 ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000d3','CD-1',0,0,0,0,'PKR','00000000-0000-0000-0000-0000000000f1','\x01','cd-1');
SELECT pg_temp.expect_eq('fixture day is closed', (SELECT count(*) FROM school.cash_days WHERE id='00000000-0000-0000-0000-0000000000d3' AND state='closed'), 1);

SET ROLE cc_api_runtime;
SELECT set_config('app.tenant_id','00000000-0000-0000-0000-0000000000a1',false),
       set_config('app.tenant_admin','false',false),
       set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b1',false),
       set_config('app.permissions','',false);

-- No close exists for 2026-12-09: a payment for that day is accepted.
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at) VALUES
 ('00000000-0000-0000-0000-0000000000e5','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',100000,'PKR','Back-dated A','cd-open-none','00000000-0000-0000-0000-0000000000f1','cash','2026-12-09T10:00:00Z');
SELECT pg_temp.expect_eq('a day with no close accepts a payment', (SELECT count(*) FROM school.fee_ledger_entries WHERE idempotency_key='cd-open-none'), 1);

-- 2026-12-10 has a cash day that is still open: accepted.
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at) VALUES
 ('00000000-0000-0000-0000-0000000000e6','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',100000,'PKR','Back-dated B','cd-open-day','00000000-0000-0000-0000-0000000000f1','cash','2026-12-10T10:00:00Z');
SELECT pg_temp.expect_eq('an open cash day accepts a payment', (SELECT count(*) FROM school.fee_ledger_entries WHERE idempotency_key='cd-open-day'), 1);

-- 2026-12-11 is closed: a back-dated payment is refused with our own SQLSTATE.
SELECT pg_temp.expect_fail('a closed cash day refuses a payment', $$INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at) VALUES ('00000000-0000-0000-0000-0000000000e7','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',100000,'PKR','Back-dated C','cd-closed','00000000-0000-0000-0000-0000000000f1','cash','2026-12-11T10:00:00Z')$$);
SELECT pg_temp.expect_eq('the refused payment is not stored', (SELECT count(*) FROM school.fee_ledger_entries WHERE idempotency_key='cd-closed'), 0);

DO $f$ BEGIN
  BEGIN
    INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at) VALUES
     ('00000000-0000-0000-0000-0000000000e8','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',100000,'PKR','Back-dated D','cd-closed-code','00000000-0000-0000-0000-0000000000f1','cash','2026-12-11T10:00:00Z');
    RAISE NOTICE 'FAIL closed day used the wrong SQLSTATE';
  EXCEPTION WHEN SQLSTATE 'CC001' THEN RAISE NOTICE 'PASS closed day uses SQLSTATE CC001';
            WHEN OTHERS THEN RAISE NOTICE 'FAIL closed day SQLSTATE %', SQLSTATE;
  END;
END $f$;

-- A reversal is the correction path, so it may post on the closed day.
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,posted_at,reverses_entry_id) VALUES
 ('00000000-0000-0000-0000-0000000000e9','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','reversal',-100000,'PKR','Reversal of cd-open-day','cd-reversal','00000000-0000-0000-0000-0000000000f1','2026-12-11T11:00:00Z','00000000-0000-0000-0000-0000000000e6');
SELECT pg_temp.expect_eq('a reversal posts on a closed day', (SELECT count(*) FROM school.fee_ledger_entries WHERE idempotency_key='cd-reversal'), 1);

-- The shift link (migration 009). Branch b1 is still in scope.
SELECT pg_temp.expect_fail('a charge cannot claim a cash day', $$INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,posted_at,cash_day_id) VALUES ('00000000-0000-0000-0000-0000000000e2','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','charge',100000,'PKR','Charge with a day','cd-charge-day','00000000-0000-0000-0000-0000000000f1','2026-12-10T10:00:00Z','00000000-0000-0000-0000-0000000000d2')$$);
-- A payment linked to the open day is accepted and the sum is one shift's cash.
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at,cash_day_id) VALUES
 ('00000000-0000-0000-0000-0000000000ea','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1','payment',70000,'PKR','Linked cash','cd-linked','00000000-0000-0000-0000-0000000000f1','cash','2026-12-10T10:00:00Z','00000000-0000-0000-0000-0000000000d2');
SELECT pg_temp.expect_eq('the linked cash sums to one shift', (SELECT coalesce(sum(amount_minor),0)::bigint FROM school.fee_ledger_entries WHERE cash_day_id='00000000-0000-0000-0000-0000000000d2' AND payment_method='cash'), 70000);
-- Another branch's day is refused by the composite foreign key.
SELECT set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b2',false);
SELECT pg_temp.expect_fail('a payment cannot point at another branch cash day', $$INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at,cash_day_id) VALUES ('00000000-0000-0000-0000-0000000000e3','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000c2','payment',100000,'PKR','Wrong day','cd-wrong-day','00000000-0000-0000-0000-0000000000f1','cash','2026-12-10T10:00:00Z','00000000-0000-0000-0000-0000000000d2')$$);

-- A close in one branch does not block another branch.
SELECT set_config('app.branch_ids','00000000-0000-0000-0000-0000000000b2',false);
INSERT INTO school.fee_ledger_entries(id,tenant_id,branch_id,student_id,entry_type,amount_minor,currency,reference,idempotency_key,actor_user_id,payment_method,posted_at) VALUES
 ('00000000-0000-0000-0000-0000000000e4','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000c2','payment',100000,'PKR','Other branch','cd-other-branch','00000000-0000-0000-0000-0000000000f1','cash','2026-12-11T10:00:00Z');
SELECT pg_temp.expect_eq('another branch is not blocked by the close', (SELECT count(*) FROM school.fee_ledger_entries WHERE idempotency_key='cd-other-branch'), 1);

RESET ROLE;
