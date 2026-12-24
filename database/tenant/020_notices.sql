-- CampusCore v9 tenant migration 020: notice dispatches and delivery attempts
-- (DAY-06 notification ladder).
--
-- Dispatches hold the operation fingerprint and result for idempotent retries.
-- Attempts hold one accepted provider send each; the monthly cost meter sums
-- attempt costs for the tenant, budget month and channel. Neither table stores
-- message text or recipient contact detail.
BEGIN;

CREATE TABLE school.notice_dispatches (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL CHECK (length(btrim(operation_id)) > 0),
    fingerprint text NOT NULL CHECK (length(btrim(fingerprint)) > 0),
    status text NOT NULL CHECK (status IN ('sent','blocked','failed')),
    channel text,
    attempts jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(attempts) = 'array'),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    CHECK (channel IS NULL OR channel IN ('in_app','push','whatsapp','sms'))
);

CREATE INDEX notice_dispatches_branch_idx
  ON school.notice_dispatches (tenant_id, branch_id, created_at DESC);

CREATE TABLE school.notice_attempts (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    provider_message_id text NOT NULL CHECK (length(btrim(provider_message_id)) > 0),
    channel text NOT NULL CHECK (channel IN ('in_app','push','whatsapp','sms')),
    status text NOT NULL CHECK (status IN ('accepted','sent','delivered','failed')),
    cost_minor bigint NOT NULL CHECK (cost_minor >= 0),
    budget_month text NOT NULL CHECK (budget_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, provider_message_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE INDEX notice_attempts_meter_idx
  ON school.notice_attempts (tenant_id, budget_month, channel);

ALTER TABLE school.notice_dispatches ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.notice_dispatches FORCE ROW LEVEL SECURITY;
ALTER TABLE school.notice_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.notice_attempts FORCE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON school.notice_dispatches
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.notice_dispatches AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

CREATE POLICY tenant_isolation ON school.notice_attempts
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.notice_attempts AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- Dispatches and attempts are never deleted. An attempt may change only its
-- delivery status and cost during reconciliation; identity and month stay fixed.
CREATE OR REPLACE FUNCTION school.notice_attempt_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
     OR NEW.provider_message_id IS DISTINCT FROM OLD.provider_message_id
     OR NEW.channel IS DISTINCT FROM OLD.channel
     OR NEW.budget_month IS DISTINCT FROM OLD.budget_month
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'notice attempt identity and budget month cannot change';
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $f$;

CREATE TRIGGER notice_attempts_guard
  BEFORE UPDATE ON school.notice_attempts
  FOR EACH ROW EXECUTE FUNCTION school.notice_attempt_guard();

CREATE TRIGGER notice_dispatches_no_delete
  BEFORE DELETE ON school.notice_dispatches
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER notice_dispatches_no_truncate
  BEFORE TRUNCATE ON school.notice_dispatches
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER notice_attempts_no_delete
  BEFORE DELETE ON school.notice_attempts
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER notice_attempts_no_truncate
  BEFORE TRUNCATE ON school.notice_attempts
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

REVOKE ALL ON school.notice_dispatches, school.notice_attempts FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.notice_dispatches TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.notice_attempts TO cc_api_runtime;

COMMIT;
