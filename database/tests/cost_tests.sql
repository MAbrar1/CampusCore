-- Cost and usage center privilege, append-only and branch checks
-- (FAM-19, migration platform/007_cost_usage.sql).
-- Executed by tests/run.sh as superuser after all migrations. Prints PASS/FAIL.
\set ON_ERROR_STOP off
CREATE OR REPLACE FUNCTION pg_temp.expect_fail(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE stmt; RAISE NOTICE 'FAIL % (statement succeeded)', name;
  EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)', name, left(SQLERRM, 60); END;
END $f$;
CREATE OR REPLACE FUNCTION pg_temp.expect_eq(name text, got bigint, want bigint) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS NOT DISTINCT FROM want THEN RAISE NOTICE 'PASS %', name; ELSE RAISE NOTICE 'FAIL % (got %, want %)', name, got, want; END IF; END $f$;

INSERT INTO platform.platform_users(id,subject_id,email_normalized,display_name,status,mfa_level) VALUES
 ('00000000-0000-0000-0000-00000000ca01','cost-operator-1','cost1@example.test','Cost Operator','active','passkey');
INSERT INTO platform.tenants(id,tenant_code,status,created_by_platform_user_id) VALUES
 ('00000000-0000-0000-0000-00000000cb01','cost-tenant-1','active','00000000-0000-0000-0000-00000000ca01'),
 ('00000000-0000-0000-0000-00000000cb02','cost-tenant-2','active','00000000-0000-0000-0000-00000000ca01');
INSERT INTO platform.tenant_branches(id,tenant_id,branch_code,branch_name,timezone_id,status,assigned_by) VALUES
 ('00000000-0000-0000-0000-00000000cc01','00000000-0000-0000-0000-00000000cb01','C1','Cost Main','Asia/Karachi','active','00000000-0000-0000-0000-00000000ca01'),
 ('00000000-0000-0000-0000-00000000cc02','00000000-0000-0000-0000-00000000cb01','C2','Cost North','Asia/Karachi','active','00000000-0000-0000-0000-00000000ca01'),
 ('00000000-0000-0000-0000-00000000cc03','00000000-0000-0000-0000-00000000cb02','C1','Other Cost School','Asia/Karachi','active','00000000-0000-0000-0000-00000000ca01');

SET ROLE cc_platform_rw;
INSERT INTO platform.cost_meter_events
 (tenant_id,branch_id,month,category,provider,metric_key,quantity,unit,unit_rate_minor,
  amount_minor,classification,allocation_method,occurred_at,idempotency_key,created_by)
VALUES
 ('00000000-0000-0000-0000-00000000cb01','00000000-0000-0000-0000-00000000cc01','2026-12','sms','provider-a','sms-sent',
  10,'sms',250,2500,'actual','direct','2026-12-10T08:00:00Z','cost-meter-0001','operator-1');
SELECT pg_temp.expect_eq('cost platform role inserts meter event', (SELECT count(*) FROM platform.cost_meter_events), 1);

SELECT pg_temp.expect_fail('cost cross-tenant branch rejected', $$INSERT INTO platform.cost_meter_events
 (tenant_id,branch_id,month,category,provider,metric_key,quantity,unit,unit_rate_minor,
  amount_minor,classification,allocation_method,occurred_at,idempotency_key,created_by)
 VALUES ('00000000-0000-0000-0000-00000000cb01','00000000-0000-0000-0000-00000000cc03','2026-12','sms','p','sms-sent',
  1,'sms',100,100,'estimated','direct','2026-12-10T08:00:00Z','cost-meter-bad-1','operator-1')$$);
SELECT pg_temp.expect_fail('cost duplicate meter idempotency key rejected', $$INSERT INTO platform.cost_meter_events
 (tenant_id,branch_id,month,category,provider,metric_key,quantity,unit,unit_rate_minor,
  amount_minor,classification,allocation_method,occurred_at,idempotency_key,created_by)
 VALUES ('00000000-0000-0000-0000-00000000cb01','00000000-0000-0000-0000-00000000cc01','2026-12','sms','p','sms-sent',
  1,'sms',100,100,'estimated','direct','2026-12-10T08:00:00Z','cost-meter-0001','operator-1')$$);

INSERT INTO platform.cost_shared_pools
 (tenant_id,month,category,provider,description,total_minor,classification,basis_metric_key,idempotency_key,created_by)
VALUES ('00000000-0000-0000-0000-00000000cb01','2026-12','cloud_compute_database','cloud-a',
 'Shared database pool',1000,'estimated','requests','cost-pool-0001','operator-1');
SELECT pg_temp.expect_eq('cost platform role inserts shared pool', (SELECT count(*) FROM platform.cost_shared_pools), 1);

INSERT INTO platform.cost_budgets
 (tenant_id,branch_id,soft_warning_minor,hard_cap_minor,auto_throttle,throttle_channels,
  last_operation_id,updated_by)
VALUES ('00000000-0000-0000-0000-00000000cb01',NULL,1000,2000,true,'["sms","whatsapp"]'::jsonb,
 'cost-budget-op-1','operator-1');
SELECT pg_temp.expect_eq('cost platform role inserts tenant budget', (SELECT count(*) FROM platform.cost_budgets), 1);
SELECT pg_temp.expect_fail('cost soft warning above hard cap rejected', $$UPDATE platform.cost_budgets
 SET soft_warning_minor=3000 WHERE tenant_id='00000000-0000-0000-0000-00000000cb01'$$);

UPDATE platform.cost_budgets SET soft_warning_minor=1200, version=version+1,
 last_operation_id='cost-budget-op-2', updated_by='operator-2'
WHERE tenant_id='00000000-0000-0000-0000-00000000cb01';
SELECT pg_temp.expect_eq('cost platform role updates budget', (SELECT count(*) FROM platform.cost_budgets WHERE version=2), 1);
SELECT pg_temp.expect_fail('cost duplicate budget scope rejected', $$INSERT INTO platform.cost_budgets
 (tenant_id,branch_id,soft_warning_minor,hard_cap_minor,last_operation_id,updated_by)
 VALUES ('00000000-0000-0000-0000-00000000cb01',NULL,1000,2000,'cost-budget-op-3','operator-1')$$);

INSERT INTO platform.cost_alerts
 (budget_id,tenant_id,month,level,spent_minor)
SELECT id,'00000000-0000-0000-0000-00000000cb01','2026-12','hard',2500 FROM platform.cost_budgets LIMIT 1;
SELECT pg_temp.expect_eq('cost platform role inserts alert', (SELECT count(*) FROM platform.cost_alerts), 1);

INSERT INTO platform.cost_active_student_counts
 (tenant_id,branch_id,month,active_students,updated_by)
VALUES ('00000000-0000-0000-0000-00000000cb01','00000000-0000-0000-0000-00000000cc01','2026-12',120,'operator-1');
SELECT pg_temp.expect_eq('cost platform role inserts active student count', (SELECT count(*) FROM platform.cost_active_student_counts), 1);

SELECT pg_temp.expect_fail('cost metric update is denied to platform role', $$UPDATE platform.cost_meter_events SET amount_minor=1$$);
SELECT pg_temp.expect_fail('cost metric delete is denied to platform role', $$DELETE FROM platform.cost_meter_events$$);
SELECT pg_temp.expect_fail('cost pool update is denied to platform role', $$UPDATE platform.cost_shared_pools SET total_minor=1$$);
SELECT pg_temp.expect_fail('cost alert delete is denied to platform role', $$DELETE FROM platform.cost_alerts$$);

RESET ROLE;
SET ROLE cc_platform_ro;
SELECT pg_temp.expect_eq('cost readonly role reads statement rows', (SELECT count(*) FROM platform.cost_meter_events), 1);
SELECT pg_temp.expect_fail('cost readonly role cannot insert meter event', $$INSERT INTO platform.cost_meter_events
 (tenant_id,branch_id,month,category,provider,metric_key,quantity,unit,unit_rate_minor,
  amount_minor,classification,allocation_method,occurred_at,idempotency_key,created_by)
 VALUES ('00000000-0000-0000-0000-00000000cb01',NULL,'2026-12','sms','p','sms-sent',
  1,'sms',100,100,'estimated','direct','2026-12-10T08:00:00Z','cost-meter-ro-1','operator-1')$$);

RESET ROLE;
SET ROLE cc_api_runtime;
SELECT pg_temp.expect_fail('tenant runtime cannot read platform cost events', $$SELECT count(*) FROM platform.cost_meter_events$$);
SELECT pg_temp.expect_fail('tenant runtime cannot read platform cost budgets', $$SELECT count(*) FROM platform.cost_budgets$$);
SELECT pg_temp.expect_fail('tenant runtime cannot write platform cost event', $$INSERT INTO platform.cost_meter_events
 (tenant_id,branch_id,month,category,provider,metric_key,quantity,unit,unit_rate_minor,
  amount_minor,classification,allocation_method,occurred_at,idempotency_key,created_by)
 VALUES ('00000000-0000-0000-0000-00000000cb01',NULL,'2026-12','sms','p','sms-sent',
  1,'sms',100,100,'estimated','direct','2026-12-10T08:00:00Z','cost-meter-tenant-1','operator-1')$$);
RESET ROLE;
SELECT pg_temp.expect_fail('cost superuser update of meter event refused', $$UPDATE platform.cost_meter_events SET amount_minor=1$$);
SELECT pg_temp.expect_fail('cost superuser delete of meter event refused', $$DELETE FROM platform.cost_meter_events$$);
SELECT pg_temp.expect_fail('cost superuser truncate of meter event refused', $$TRUNCATE platform.cost_meter_events$$);
