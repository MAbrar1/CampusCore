-- CampusCore v9 tenant migration 021: gate scans, collector approvals and
-- pickup decisions (DAY-07 gate scan and release).
--
-- Scan and pickup rows are append-only evidence. Idempotency is keyed by the
-- tenant operation id. Device time and revocation cache age are stored so a
-- stale offline verification is never shown as fresh after a restart.
BEGIN;

CREATE TABLE school.gate_scans (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL CHECK (length(btrim(operation_id)) > 0),
    credential_ref text NOT NULL CHECK (length(btrim(credential_ref)) > 0),
    student_id uuid NOT NULL,
    direction text NOT NULL CHECK (direction IN ('in','out')),
    method text NOT NULL CHECK (method IN ('qr','rfid','biometric','manual')),
    gate_device_id text NOT NULL DEFAULT '',
    device_time timestamptz NOT NULL,
    cache_age_seconds bigint NOT NULL CHECK (cache_age_seconds >= 0),
    verified_fresh boolean NOT NULL DEFAULT false,
    freshness text NOT NULL CHECK (freshness IN ('verified_fresh','verified_stale','revoked')),
    warning text NOT NULL DEFAULT '',
    received_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);

CREATE INDEX gate_scans_branch_idx
  ON school.gate_scans (tenant_id, branch_id, device_time DESC);

CREATE TABLE school.gate_collector_approvals (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    student_id uuid NOT NULL,
    collector_id text NOT NULL CHECK (length(btrim(collector_id)) > 0),
    display_name text NOT NULL CHECK (length(btrim(display_name)) > 0),
    relationship text NOT NULL DEFAULT '',
    approved boolean NOT NULL DEFAULT false,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, student_id, collector_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);

CREATE TABLE school.gate_pickups (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL CHECK (length(btrim(operation_id)) > 0),
    scan_id uuid NOT NULL,
    student_id uuid NOT NULL,
    collector_id text NOT NULL CHECK (length(btrim(collector_id)) > 0),
    collector_name text NOT NULL DEFAULT '',
    status text NOT NULL CHECK (status IN ('released','blocked')),
    reason text NOT NULL DEFAULT '',
    escalated boolean NOT NULL DEFAULT false,
    freshness text NOT NULL CHECK (freshness IN ('verified_fresh','verified_stale','revoked')),
    warning text NOT NULL DEFAULT '',
    device_time timestamptz NOT NULL,
    cache_age_seconds bigint NOT NULL CHECK (cache_age_seconds >= 0),
    recorded_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, scan_id) REFERENCES school.gate_scans(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id),
    CHECK (status <> 'released' OR escalated = false),
    CHECK (status <> 'blocked' OR escalated = true)
);

CREATE INDEX gate_pickups_escalated_idx
  ON school.gate_pickups (tenant_id, branch_id, escalated, recorded_at DESC);

ALTER TABLE school.gate_scans ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.gate_scans FORCE ROW LEVEL SECURITY;
ALTER TABLE school.gate_collector_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.gate_collector_approvals FORCE ROW LEVEL SECURITY;
ALTER TABLE school.gate_pickups ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.gate_pickups FORCE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON school.gate_scans
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.gate_scans AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

CREATE POLICY tenant_isolation ON school.gate_collector_approvals
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.gate_collector_approvals AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

CREATE POLICY tenant_isolation ON school.gate_pickups
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.gate_pickups AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

CREATE TRIGGER gate_scans_no_mutate
  BEFORE UPDATE OR DELETE ON school.gate_scans
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER gate_scans_no_truncate
  BEFORE TRUNCATE ON school.gate_scans
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER gate_pickups_no_mutate
  BEFORE UPDATE OR DELETE ON school.gate_pickups
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER gate_pickups_no_truncate
  BEFORE TRUNCATE ON school.gate_pickups
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER gate_collector_approvals_no_truncate
  BEFORE TRUNCATE ON school.gate_collector_approvals
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

REVOKE ALL ON school.gate_scans, school.gate_collector_approvals, school.gate_pickups FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.gate_scans TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.gate_collector_approvals TO cc_api_runtime;
GRANT SELECT, INSERT ON school.gate_pickups TO cc_api_runtime;

COMMIT;
