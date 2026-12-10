-- CampusCore v9 platform control-plane database.
-- Apply with a migration principal; runtime principals must not own schema objects.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS platform;

CREATE TABLE platform.platform_users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    subject_id text NOT NULL UNIQUE,
    email_normalized text NOT NULL UNIQUE,
    display_name text NOT NULL,
    status text NOT NULL CHECK (status IN ('active','suspended','disabled')),
    mfa_level text NOT NULL CHECK (mfa_level IN ('passkey','mfa','restricted')),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform.platform_roles (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    role_code text NOT NULL UNIQUE CHECK (role_code IN ('super_admin','platform_support','platform_billing','platform_security','platform_auditor','platform_release')),
    permissions_json jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform.platform_user_roles (
    platform_user_id uuid NOT NULL REFERENCES platform.platform_users(id),
    platform_role_id uuid NOT NULL REFERENCES platform.platform_roles(id),
    granted_by uuid NOT NULL REFERENCES platform.platform_users(id),
    granted_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz,
    revoked_at timestamptz,
    PRIMARY KEY (platform_user_id, platform_role_id, granted_at),
    CHECK (expires_at IS NULL OR expires_at > granted_at)
);

CREATE TABLE platform.platform_config_versions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    config_key text NOT NULL,
    version bigint NOT NULL CHECK (version > 0),
    value_json jsonb NOT NULL,
    published_by uuid NOT NULL REFERENCES platform.platform_users(id),
    published_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (config_key, version)
);

CREATE TABLE platform.tenants (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_code text NOT NULL UNIQUE,
    status text NOT NULL CHECK (status IN ('provisioning','trial','active','grace','suspended','closed','purging','purged')),
    created_by_platform_user_id uuid NOT NULL REFERENCES platform.platform_users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    suspended_at timestamptz,
    purge_after timestamptz
);

CREATE TABLE platform.branch_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    requested_by_subject text NOT NULL,
    requested_name text NOT NULL,
    requested_timezone text NOT NULL,
    rationale text NOT NULL,
    requested_at timestamptz NOT NULL DEFAULT now(),
    state text NOT NULL CHECK (state IN ('pending','approved','rejected','withdrawn')),
    decided_by uuid REFERENCES platform.platform_users(id),
    decided_at timestamptz,
    decision_reason text
);
CREATE INDEX branch_requests_tenant_state_idx ON platform.branch_requests(tenant_id, state, requested_at DESC);

CREATE TABLE platform.tenant_admins (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    principal_subject_id text NOT NULL,
    status text NOT NULL CHECK (status IN ('invited','active','suspended','disabled','replaced')),
    created_by_platform_user_id uuid NOT NULL REFERENCES platform.platform_users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    ended_at timestamptz
);
-- History is kept; exactly one non-ended admin per tenant (ownership transfer = new row).
CREATE UNIQUE INDEX tenant_admins_one_current_uq ON platform.tenant_admins(tenant_id) WHERE ended_at IS NULL;

CREATE TABLE platform.plans (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL,
    version integer NOT NULL CHECK (version > 0),
    price_minor bigint NOT NULL CHECK (price_minor >= 0),
    currency char(3) NOT NULL,
    limits_json jsonb NOT NULL,
    effective_from timestamptz NOT NULL,
    effective_to timestamptz,
    UNIQUE(code, version),
    CHECK (effective_to IS NULL OR effective_to > effective_from)
);

CREATE TABLE platform.subscriptions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    plan_id uuid NOT NULL REFERENCES platform.plans(id),
    state text NOT NULL CHECK (state IN ('pending','active','past_due','grace','suspended','cancelled','expired')),
    period_start timestamptz NOT NULL,
    period_end timestamptz NOT NULL,
    billing_currency char(3) NOT NULL,
    external_reference text,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (period_end > period_start)
);
CREATE INDEX subscriptions_tenant_state_idx ON platform.subscriptions(tenant_id, state, period_end DESC);

CREATE TABLE platform.feature_flags (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    flag_key text NOT NULL UNIQUE,
    description text NOT NULL,
    default_state boolean NOT NULL DEFAULT false,
    kill_switch boolean NOT NULL DEFAULT false,
    minimum_app_version text,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform.feature_flag_assignments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    flag_id uuid NOT NULL REFERENCES platform.feature_flags(id),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid,
    state boolean NOT NULL,
    rollout_percent smallint NOT NULL DEFAULT 100 CHECK (rollout_percent BETWEEN 0 AND 100),
    starts_at timestamptz,
    ends_at timestamptz,
    CHECK (ends_at IS NULL OR starts_at IS NULL OR ends_at > starts_at)
);
CREATE UNIQUE INDEX feature_flag_assignments_target_uq ON platform.feature_flag_assignments(flag_id, tenant_id, COALESCE(branch_id, '00000000-0000-0000-0000-000000000000'::uuid));

CREATE TABLE platform.tenant_entitlements (
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    entitlement_key text NOT NULL,
    value_json jsonb NOT NULL,
    source_type text NOT NULL CHECK (source_type IN ('plan','super_admin_override','trial_policy')),
    source_id uuid,
    locked_by_platform boolean NOT NULL DEFAULT false,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, entitlement_key)
);

CREATE TABLE platform.trials (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL UNIQUE REFERENCES platform.tenants(id),
    state text NOT NULL CHECK (state IN ('invited','active','expiring','paused','grace','locked','revoked','converted','purge_scheduled','purged')),
    starts_at timestamptz,
    ends_at timestamptz,
    granted_days smallint CHECK (granted_days IS NULL OR granted_days BETWEEN 10 AND 15),
    paused_at timestamptz,
    grace_days smallint NOT NULL DEFAULT 3 CHECK (grace_days BETWEEN 0 AND 7),
    policy_json jsonb NOT NULL,
    cost_ceiling_minor bigint CHECK (cost_ceiling_minor IS NULL OR cost_ceiling_minor >= 0),
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_by_platform_user_id uuid NOT NULL REFERENCES platform.platform_users(id),
    CHECK (starts_at IS NULL OR ends_at IS NULL OR ends_at > starts_at)
);

CREATE TABLE platform.trial_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    trial_id uuid NOT NULL REFERENCES platform.trials(id),
    actor_platform_user_id uuid REFERENCES platform.platform_users(id),
    action text NOT NULL CHECK (action IN ('grant','start','extend','shorten','pause','resume','change_grace','lock','revoke','restore','convert','schedule_purge','purge')),
    days_delta smallint CHECK (days_delta IS NULL OR days_delta BETWEEN -60 AND 60),
    reason text NOT NULL CHECK (length(trim(reason)) > 0),
    before_json jsonb,
    after_json jsonb NOT NULL,
    idempotency_key text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (trial_id, idempotency_key)
);
CREATE INDEX trial_events_trial_time_idx ON platform.trial_events(trial_id, created_at);

CREATE TABLE platform.tenant_key_envelopes (
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    key_version integer NOT NULL CHECK (key_version > 0),
    kms_key_reference text NOT NULL,
    wrapped_data_key bytea NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    retired_at timestamptz,
    PRIMARY KEY (tenant_id, key_version)
);

CREATE TABLE platform.support_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    operator_id uuid NOT NULL REFERENCES platform.platform_users(id),
    granted_by_admin_subject text NOT NULL,
    scope_json jsonb NOT NULL,
    reason text NOT NULL,
    granted_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    CHECK (expires_at > granted_at)
);

CREATE TABLE platform.devices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    device_kind text NOT NULL CHECK (device_kind IN ('windows_desktop','android','ios','edge_node','super_admin_console')),
    public_key bytea NOT NULL,
    public_key_sha256 bytea NOT NULL UNIQUE,
    status text NOT NULL CHECK (status IN ('pending','active','revoked','retired')),
    registered_at timestamptz NOT NULL DEFAULT now(),
    last_seen_at timestamptz,
    revoked_at timestamptz
);
CREATE INDEX devices_tenant_status_idx ON platform.devices(tenant_id, status);

CREATE TABLE platform.offline_leases (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    device_id uuid NOT NULL REFERENCES platform.devices(id),
    lease_seq bigint NOT NULL CHECK (lease_seq > 0),
    issued_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    server_time_anchor timestamptz NOT NULL,
    entitlement_version bigint NOT NULL,
    revocation_epoch bigint NOT NULL,
    key_id text NOT NULL,
    claims_hash bytea NOT NULL,
    signature bytea NOT NULL,
    UNIQUE(device_id, lease_seq),
    CHECK (expires_at > issued_at)
);
CREATE INDEX offline_leases_tenant_device_idx ON platform.offline_leases(tenant_id, device_id, lease_seq DESC);

CREATE TABLE platform.usage_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_id uuid,
    service_key text NOT NULL,
    metric_key text NOT NULL,
    quantity numeric(24,8) NOT NULL CHECK (quantity >= 0),
    unit text NOT NULL,
    measured_at timestamptz NOT NULL,
    evidence_source text NOT NULL CHECK (evidence_source IN ('provider_export','application_meter','manual_reconciliation')),
    classification text NOT NULL CHECK (classification IN ('actual','estimated','unallocated')),
    idempotency_key text NOT NULL UNIQUE,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX usage_events_tenant_time_idx ON platform.usage_events(tenant_id, measured_at DESC);

CREATE TABLE platform.provider_invoice_lines (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    provider text NOT NULL,
    billing_account_ref text NOT NULL,
    invoice_ref text NOT NULL,
    line_ref text NOT NULL,
    period_start date NOT NULL,
    period_end date NOT NULL,
    amount_minor bigint NOT NULL,
    currency char(3) NOT NULL,
    allocated_tenant_id uuid REFERENCES platform.tenants(id),
    allocation_method text NOT NULL,
    fx_rate numeric(24,10),
    imported_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(provider, billing_account_ref, invoice_ref, line_ref),
    CHECK (period_end >= period_start)
);

CREATE TABLE platform.audit_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    chain_id text NOT NULL DEFAULT 'platform',
    seq bigint NOT NULL CHECK (seq > 0),
    actor_platform_user_id uuid REFERENCES platform.platform_users(id),
    tenant_id uuid REFERENCES platform.tenants(id),
    action text NOT NULL,
    target_type text NOT NULL,
    target_id text NOT NULL,
    reason text,
    request_id text NOT NULL,
    before_hash bytea,
    after_hash bytea,
    previous_event_hash bytea,
    event_hash bytea NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (chain_id, seq)               -- concurrent writers cannot fork the chain
);
CREATE INDEX platform_audit_tenant_time_idx ON platform.audit_events(tenant_id, created_at DESC);

CREATE OR REPLACE FUNCTION platform.audit_event_hash(prev bytea, p_seq bigint, p_actor uuid, p_action text,
  p_ttype text, p_tid text, p_reason text, p_req text, p_at timestamptz) RETURNS bytea
LANGUAGE sql IMMUTABLE AS $f$
  SELECT digest(coalesce(prev,'\x'::bytea) || convert_to(p_seq::text || '|' || coalesce(p_actor::text,'') || '|' || p_action || '|' ||
    p_ttype || '|' || p_tid || '|' || coalesce(p_reason,'') || '|' || p_req || '|' ||
    to_char(p_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US'), 'UTF8'), 'sha256')
$f$;

-- Seals the row: forces seq = previous+1 and computes the hash chain server-side.
CREATE OR REPLACE FUNCTION platform.audit_seal() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE last_row platform.audit_events%ROWTYPE;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('audit:' || NEW.chain_id));
  SELECT * INTO last_row FROM platform.audit_events WHERE chain_id = NEW.chain_id ORDER BY seq DESC LIMIT 1;
  NEW.seq := coalesce(last_row.seq, 0) + 1;
  NEW.previous_event_hash := last_row.event_hash;
  NEW.created_at := coalesce(NEW.created_at, now());
  NEW.event_hash := platform.audit_event_hash(NEW.previous_event_hash, NEW.seq, NEW.actor_platform_user_id,
    NEW.action, NEW.target_type, NEW.target_id, NEW.reason, NEW.request_id, NEW.created_at);
  RETURN NEW;
END $f$;
CREATE TRIGGER platform_audit_seal BEFORE INSERT ON platform.audit_events
FOR EACH ROW EXECUTE FUNCTION platform.audit_seal();

CREATE OR REPLACE FUNCTION platform.reject_audit_mutation() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN RAISE EXCEPTION 'platform audit events are append-only'; END $f$;
CREATE TRIGGER platform_audit_no_update BEFORE UPDATE OR DELETE ON platform.audit_events
FOR EACH ROW EXECUTE FUNCTION platform.reject_audit_mutation();
CREATE TRIGGER platform_audit_no_truncate BEFORE TRUNCATE ON platform.audit_events
FOR EACH STATEMENT EXECUTE FUNCTION platform.reject_audit_mutation();

-- Returns the first broken seq in a chain, or NULL when intact.
CREATE OR REPLACE FUNCTION platform.verify_audit_chain(p_chain text DEFAULT 'platform') RETURNS bigint
LANGUAGE plpgsql STABLE AS $f$
DECLARE r record; prev bytea := NULL; expect bigint := 1;
BEGIN
  FOR r IN SELECT * FROM platform.audit_events WHERE chain_id = p_chain ORDER BY seq LOOP
    IF r.seq <> expect OR r.previous_event_hash IS DISTINCT FROM prev OR
       r.event_hash <> platform.audit_event_hash(prev, r.seq, r.actor_platform_user_id, r.action, r.target_type,
         r.target_id, r.reason, r.request_id, r.created_at) THEN
      RETURN r.seq;
    END IF;
    prev := r.event_hash; expect := expect + 1;
  END LOOP;
  RETURN NULL;
END $f$;

-- ---------------------------------------------------------------------------
-- v8 additions
-- ---------------------------------------------------------------------------
INSERT INTO platform.platform_roles(role_code, permissions_json) VALUES
 ('super_admin','["*"]'),('platform_support','["support.session","tenant.read_health"]'),
 ('platform_billing','["billing.*","plan.read"]'),('platform_security','["audit.read","security.*","revoke.device"]'),
 ('platform_auditor','["audit.read"]'),('platform_release','["release.*"]')
ON CONFLICT (role_code) DO NOTHING;

CREATE TABLE platform.tenant_branches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    branch_code text NOT NULL,
    status text NOT NULL CHECK (status IN ('provisioning','active','suspended','retired')),
    assigned_by uuid NOT NULL REFERENCES platform.platform_users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, branch_code)
);

CREATE TABLE platform.entitlement_snapshots (
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    version bigint NOT NULL CHECK (version > 0),
    policy_hash bytea NOT NULL,
    payload_json jsonb NOT NULL,
    key_id text NOT NULL,
    signature bytea NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, version)
);

CREATE TABLE platform.revocation_epochs (
    tenant_id uuid PRIMARY KEY REFERENCES platform.tenants(id),
    epoch bigint NOT NULL DEFAULT 0 CHECK (epoch >= 0),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform.dual_control_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    action text NOT NULL,
    tenant_id uuid REFERENCES platform.tenants(id),
    requested_by uuid NOT NULL REFERENCES platform.platform_users(id),
    approved_by uuid REFERENCES platform.platform_users(id),
    reason text NOT NULL CHECK (length(trim(reason)) > 0),
    state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','approved','rejected','expired','executed')),
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (approved_by IS NULL OR approved_by <> requested_by)   -- requester can never self-approve
);

CREATE TABLE platform.release_channels (
    code text PRIMARY KEY CHECK (code IN ('canary','pilot','stable','lts'))
);
INSERT INTO platform.release_channels VALUES ('canary'),('pilot'),('stable'),('lts') ON CONFLICT DO NOTHING;
CREATE TABLE platform.releases (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    component text NOT NULL CHECK (component IN ('desktop','mobile','console','edge','server')),
    version text NOT NULL,
    channel text NOT NULL REFERENCES platform.release_channels(code),
    artifact_sha256 bytea NOT NULL,
    signature bytea NOT NULL,
    min_supported_version text,
    killed boolean NOT NULL DEFAULT false,
    published_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (component, version)
);
CREATE TABLE platform.rollout_assignments (
    release_id uuid NOT NULL REFERENCES platform.releases(id),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    rollout_percent smallint NOT NULL DEFAULT 100 CHECK (rollout_percent BETWEEN 0 AND 100),
    PRIMARY KEY (release_id, tenant_id)
);

CREATE TABLE platform.incidents (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    severity text NOT NULL CHECK (severity IN ('sev1','sev2','sev3','sev4')),
    title text NOT NULL,
    state text NOT NULL CHECK (state IN ('open','mitigating','resolved','postmortem')),
    commander uuid REFERENCES platform.platform_users(id),
    opened_at timestamptz NOT NULL DEFAULT now(),
    resolved_at timestamptz
);

CREATE TABLE platform.invoices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    invoice_number text NOT NULL UNIQUE,
    currency char(3) NOT NULL,
    total_minor bigint NOT NULL CHECK (total_minor >= 0),
    state text NOT NULL CHECK (state IN ('draft','issued','paid','void','overdue')),
    issued_at timestamptz, due_at timestamptz
);
CREATE TABLE platform.invoice_lines (
    invoice_id uuid NOT NULL REFERENCES platform.invoices(id),
    line_no smallint NOT NULL,
    description text NOT NULL,
    quantity numeric(18,4) NOT NULL CHECK (quantity >= 0),
    unit_minor bigint NOT NULL CHECK (unit_minor >= 0),
    PRIMARY KEY (invoice_id, line_no)
);

CREATE TABLE platform.tenant_data_residency (
    tenant_id uuid PRIMARY KEY REFERENCES platform.tenants(id),
    region text NOT NULL,
    placement_cell text NOT NULL,
    changed_by uuid NOT NULL REFERENCES platform.platform_users(id),
    changed_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform.admin_ownership_transfers (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    from_subject text NOT NULL,
    to_subject text NOT NULL CHECK (to_subject <> from_subject),
    dual_control_id uuid NOT NULL REFERENCES platform.dual_control_requests(id),
    completed_at timestamptz
);

-- Least privilege: nothing is public; the tenant runtime role never sees this schema.
REVOKE ALL ON SCHEMA platform FROM PUBLIC;
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='cc_platform_rw') THEN CREATE ROLE cc_platform_rw NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='cc_platform_ro') THEN CREATE ROLE cc_platform_ro NOLOGIN; END IF;
END $r$;
GRANT USAGE ON SCHEMA platform TO cc_platform_rw, cc_platform_ro;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA platform TO cc_platform_rw;
GRANT SELECT ON ALL TABLES IN SCHEMA platform TO cc_platform_ro;
REVOKE UPDATE ON platform.audit_events FROM cc_platform_rw;

COMMIT;
