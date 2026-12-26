-- CampusCore v9 platform migration 007: Cost and usage center
-- (FAM-19: CU-01 monthly cost statement, CU-02 cost attribution engine,
-- CU-05 budgets, caps and alerts).
--
-- The cost center is a platform control-plane surface. Every row carries a
-- tenant_id and an optional branch_id. Tenant runtime roles have no schema
-- access to platform; only cc_platform_rw / cc_platform_ro are granted here.
-- Meter events, shared pools and alerts are append-only. Money is integer
-- minor units. Usage-share allocation and unallocated remainders are computed
-- from stored events so a statement always reconciles to its lines.
BEGIN;

CREATE TABLE platform.cost_meter_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid REFERENCES platform.tenant_branches(id),
    month text NOT NULL CHECK (month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    category text NOT NULL CHECK (category IN (
        'cloud_compute_database','network','storage_backup','sync',
        'sms','whatsapp','voice','ai_ocr','email','payment_fees',
        'hardware_service','other')),
    provider text NOT NULL CHECK (length(btrim(provider)) BETWEEN 1 AND 120),
    metric_key text NOT NULL CHECK (length(btrim(metric_key)) BETWEEN 1 AND 120),
    quantity numeric(18,4) NOT NULL CHECK (quantity >= 0),
    unit text NOT NULL CHECK (length(btrim(unit)) BETWEEN 1 AND 40),
    unit_rate_minor bigint NOT NULL CHECK (unit_rate_minor >= 0),
    currency char(3) NOT NULL DEFAULT 'PKR',
    native_currency char(3) NOT NULL DEFAULT 'PKR',
    fx_rate numeric(18,6) NOT NULL DEFAULT 1 CHECK (fx_rate > 0),
    fx_captured_at timestamptz NOT NULL DEFAULT now(),
    amount_minor bigint NOT NULL CHECK (amount_minor >= 0),
    classification text NOT NULL CHECK (classification IN ('actual','estimated')),
    allocation_method text NOT NULL CHECK (allocation_method IN ('direct','usage_share')),
    invoice_ref text NOT NULL DEFAULT '',
    reconciliation_status text NOT NULL DEFAULT 'pending'
        CHECK (reconciliation_status IN ('pending','reconciled','variance')),
    occurred_at timestamptz NOT NULL,
    idempotency_key text NOT NULL CHECK (length(btrim(idempotency_key)) >= 8),
    created_by text NOT NULL CHECK (length(btrim(created_by)) > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, idempotency_key)
);
CREATE INDEX cost_meter_events_scope_idx
    ON platform.cost_meter_events (tenant_id, month, category);
CREATE INDEX cost_meter_events_branch_idx
    ON platform.cost_meter_events (tenant_id, branch_id, month);

CREATE TABLE platform.cost_shared_pools (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid REFERENCES platform.tenant_branches(id),
    month text NOT NULL CHECK (month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    category text NOT NULL CHECK (category IN (
        'cloud_compute_database','network','storage_backup','sync',
        'sms','whatsapp','voice','ai_ocr','email','payment_fees',
        'hardware_service','other')),
    provider text NOT NULL CHECK (length(btrim(provider)) BETWEEN 1 AND 120),
    description text NOT NULL CHECK (length(btrim(description)) BETWEEN 2 AND 200),
    total_minor bigint NOT NULL CHECK (total_minor > 0),
    currency char(3) NOT NULL DEFAULT 'PKR',
    classification text NOT NULL CHECK (classification IN ('actual','estimated')),
    allocation_method text NOT NULL DEFAULT 'usage_share' CHECK (allocation_method = 'usage_share'),
    basis_metric_key text NOT NULL CHECK (length(btrim(basis_metric_key)) BETWEEN 1 AND 120),
    invoice_ref text NOT NULL DEFAULT '',
    reconciliation_status text NOT NULL DEFAULT 'pending'
        CHECK (reconciliation_status IN ('pending','reconciled','variance')),
    idempotency_key text NOT NULL CHECK (length(btrim(idempotency_key)) >= 8),
    created_by text NOT NULL CHECK (length(btrim(created_by)) > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, idempotency_key)
);
CREATE INDEX cost_shared_pools_scope_idx
    ON platform.cost_shared_pools (tenant_id, month);

CREATE TABLE platform.cost_budgets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid REFERENCES platform.tenant_branches(id),
    soft_warning_minor bigint NOT NULL CHECK (soft_warning_minor >= 0),
    hard_cap_minor bigint NOT NULL CHECK (hard_cap_minor > 0),
    auto_throttle boolean NOT NULL DEFAULT false,
    throttle_channels jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(throttle_channels) = 'array'),
    currency char(3) NOT NULL DEFAULT 'PKR',
    enabled boolean NOT NULL DEFAULT true,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    last_operation_id text NOT NULL CHECK (length(btrim(last_operation_id)) >= 8),
    updated_by text NOT NULL CHECK (length(btrim(updated_by)) > 0),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CHECK (soft_warning_minor <= hard_cap_minor)
);
CREATE UNIQUE INDEX cost_budgets_scope_uq
    ON platform.cost_budgets (tenant_id, (COALESCE(branch_id, '00000000-0000-0000-0000-000000000000'::uuid)));

CREATE TABLE platform.cost_alerts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    budget_id uuid NOT NULL REFERENCES platform.cost_budgets(id),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid REFERENCES platform.tenant_branches(id),
    month text NOT NULL CHECK (month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    level text NOT NULL CHECK (level IN ('soft','hard')),
    spent_minor bigint NOT NULL CHECK (spent_minor >= 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (budget_id, month, level)
);
CREATE INDEX cost_alerts_scope_idx
    ON platform.cost_alerts (tenant_id, month, level);

CREATE TABLE platform.cost_active_student_counts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid REFERENCES platform.tenant_branches(id),
    month text NOT NULL CHECK (month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    active_students integer NOT NULL CHECK (active_students >= 0),
    updated_by text NOT NULL CHECK (length(btrim(updated_by)) > 0),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX cost_active_students_scope_uq
    ON platform.cost_active_student_counts
       (tenant_id, (COALESCE(branch_id, '00000000-0000-0000-0000-000000000000'::uuid)), month);

-- A branch on any cost row must belong to the same tenant.
CREATE OR REPLACE FUNCTION platform.cost_branch_same_tenant() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.branch_id IS NULL THEN
    RETURN NEW;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM platform.tenant_branches b
                 WHERE b.id = NEW.branch_id AND b.tenant_id = NEW.tenant_id) THEN
    RAISE EXCEPTION 'cost branch must belong to the same tenant';
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER cost_meter_events_branch_same_tenant
    BEFORE INSERT OR UPDATE OF branch_id, tenant_id ON platform.cost_meter_events
    FOR EACH ROW EXECUTE FUNCTION platform.cost_branch_same_tenant();
CREATE TRIGGER cost_shared_pools_branch_same_tenant
    BEFORE INSERT OR UPDATE OF branch_id, tenant_id ON platform.cost_shared_pools
    FOR EACH ROW EXECUTE FUNCTION platform.cost_branch_same_tenant();
CREATE TRIGGER cost_budgets_branch_same_tenant
    BEFORE INSERT OR UPDATE OF branch_id, tenant_id ON platform.cost_budgets
    FOR EACH ROW EXECUTE FUNCTION platform.cost_branch_same_tenant();
CREATE TRIGGER cost_alerts_branch_same_tenant
    BEFORE INSERT OR UPDATE OF branch_id, tenant_id ON platform.cost_alerts
    FOR EACH ROW EXECUTE FUNCTION platform.cost_branch_same_tenant();
CREATE TRIGGER cost_active_students_branch_same_tenant
    BEFORE INSERT OR UPDATE OF branch_id, tenant_id ON platform.cost_active_student_counts
    FOR EACH ROW EXECUTE FUNCTION platform.cost_branch_same_tenant();

-- Append-only meter events, pools and alerts; budgets and student counts can
-- change under optimistic version or scope uniqueness.
CREATE OR REPLACE FUNCTION platform.cost_reject_mutation() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  RAISE EXCEPTION 'cost records are append-only';
END $f$;

CREATE TRIGGER cost_meter_events_no_update
    BEFORE UPDATE ON platform.cost_meter_events
    FOR EACH ROW EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_meter_events_no_delete
    BEFORE DELETE ON platform.cost_meter_events
    FOR EACH ROW EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_meter_events_no_truncate
    BEFORE TRUNCATE ON platform.cost_meter_events
    FOR EACH STATEMENT EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_shared_pools_no_update
    BEFORE UPDATE ON platform.cost_shared_pools
    FOR EACH ROW EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_shared_pools_no_delete
    BEFORE DELETE ON platform.cost_shared_pools
    FOR EACH ROW EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_shared_pools_no_truncate
    BEFORE TRUNCATE ON platform.cost_shared_pools
    FOR EACH STATEMENT EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_alerts_no_update
    BEFORE UPDATE ON platform.cost_alerts
    FOR EACH ROW EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_alerts_no_delete
    BEFORE DELETE ON platform.cost_alerts
    FOR EACH ROW EXECUTE FUNCTION platform.cost_reject_mutation();
CREATE TRIGGER cost_alerts_no_truncate
    BEFORE TRUNCATE ON platform.cost_alerts
    FOR EACH STATEMENT EXECUTE FUNCTION platform.cost_reject_mutation();

REVOKE ALL ON platform.cost_meter_events FROM PUBLIC;
REVOKE ALL ON platform.cost_shared_pools FROM PUBLIC;
REVOKE ALL ON platform.cost_budgets FROM PUBLIC;
REVOKE ALL ON platform.cost_alerts FROM PUBLIC;
REVOKE ALL ON platform.cost_active_student_counts FROM PUBLIC;

GRANT SELECT, INSERT ON platform.cost_meter_events TO cc_platform_rw;
GRANT SELECT, INSERT ON platform.cost_shared_pools TO cc_platform_rw;
GRANT SELECT, INSERT, UPDATE ON platform.cost_budgets TO cc_platform_rw;
GRANT SELECT, INSERT ON platform.cost_alerts TO cc_platform_rw;
GRANT SELECT, INSERT, UPDATE ON platform.cost_active_student_counts TO cc_platform_rw;

GRANT SELECT ON platform.cost_meter_events TO cc_platform_ro;
GRANT SELECT ON platform.cost_shared_pools TO cc_platform_ro;
GRANT SELECT ON platform.cost_budgets TO cc_platform_ro;
GRANT SELECT ON platform.cost_alerts TO cc_platform_ro;
GRANT SELECT ON platform.cost_active_student_counts TO cc_platform_ro;

COMMIT;
