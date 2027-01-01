-- CampusCore v9 tenant migration 055: Defaulter management (SLC-001, C-09).
--
-- C-09 adds ageing, a kind-tone reminder ladder (reminder, call, meeting),
-- promise-to-pay tracking and a family-level view. Both tables are append-only:
-- a ladder stage and a promise decision are new rows, never edits. The current
-- promise state is derived from its event order, and unique partial indexes
-- stop a second terminal decision under concurrency.
BEGIN;

CREATE TABLE school.defaulter_stage_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    student_id uuid NOT NULL,
    family_id text NOT NULL DEFAULT '',
    stage text NOT NULL CHECK (stage IN ('reminder','call','meeting')),
    message text NOT NULL CHECK (char_length(btrim(message)) > 0 AND char_length(message) <= 500),
    operation_id text NOT NULL CHECK (char_length(btrim(operation_id)) > 0),
    actor_user_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, operation_id),
    UNIQUE (tenant_id, branch_id, student_id, stage),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);
CREATE INDEX defaulter_stage_events_branch_idx
  ON school.defaulter_stage_events (tenant_id, branch_id, created_at, id);

CREATE TABLE school.defaulter_promise_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    promise_id uuid NOT NULL,
    student_id uuid NOT NULL,
    family_id text NOT NULL DEFAULT '',
    kind text NOT NULL CHECK (kind IN ('created','kept','broken','cancelled')),
    amount_minor bigint NOT NULL CHECK (amount_minor > 0),
    currency char(3) NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    promised_on date NOT NULL,
    note text NOT NULL DEFAULT '',
    operation_id text NOT NULL CHECK (char_length(btrim(operation_id)) > 0),
    actor_user_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);
CREATE INDEX defaulter_promise_events_branch_idx
  ON school.defaulter_promise_events (tenant_id, branch_id, created_at, id);
CREATE UNIQUE INDEX defaulter_promise_one_created
  ON school.defaulter_promise_events (tenant_id, promise_id) WHERE kind = 'created';
CREATE UNIQUE INDEX defaulter_promise_one_decision
  ON school.defaulter_promise_events (tenant_id, promise_id)
  WHERE kind IN ('kept','broken','cancelled');

-- A promise starts once and closes at most once. The guard works with the
-- partial unique indexes, so two devices cannot both close one promise.
CREATE FUNCTION school.defaulter_promise_event_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.kind = 'created' THEN
    IF EXISTS (
      SELECT 1 FROM school.defaulter_promise_events e
      WHERE e.tenant_id = NEW.tenant_id AND e.promise_id = NEW.promise_id
    ) THEN
      RAISE EXCEPTION 'defaulter promise already exists';
    END IF;
  ELSE
    IF NOT EXISTS (
      SELECT 1 FROM school.defaulter_promise_events e
      WHERE e.tenant_id = NEW.tenant_id AND e.promise_id = NEW.promise_id
        AND e.kind = 'created'
    ) THEN
      RAISE EXCEPTION 'defaulter promise does not exist';
    END IF;
    IF EXISTS (
      SELECT 1 FROM school.defaulter_promise_events e
      WHERE e.tenant_id = NEW.tenant_id AND e.promise_id = NEW.promise_id
        AND e.kind IN ('kept','broken','cancelled')
    ) THEN
      RAISE EXCEPTION 'defaulter promise is already decided';
    END IF;
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER defaulter_promise_event_guard
  BEFORE INSERT ON school.defaulter_promise_events
  FOR EACH ROW EXECUTE FUNCTION school.defaulter_promise_event_guard();

-- Tenant isolation and branch scope on both tables.
ALTER TABLE school.defaulter_stage_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.defaulter_stage_events FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.defaulter_stage_events
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.defaulter_stage_events AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

ALTER TABLE school.defaulter_promise_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.defaulter_promise_events FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.defaulter_promise_events
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.defaulter_promise_events AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- Append-only: a reminder or promise decision is evidence and never changes.
CREATE TRIGGER defaulter_stage_events_no_mutate
  BEFORE UPDATE OR DELETE ON school.defaulter_stage_events
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER defaulter_stage_events_no_truncate
  BEFORE TRUNCATE ON school.defaulter_stage_events
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER defaulter_promise_events_no_mutate
  BEFORE UPDATE OR DELETE ON school.defaulter_promise_events
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER defaulter_promise_events_no_truncate
  BEFORE TRUNCATE ON school.defaulter_promise_events
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT ON school.defaulter_stage_events TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.defaulter_stage_events FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.defaulter_promise_events TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.defaulter_promise_events FROM cc_api_runtime;

COMMIT;
