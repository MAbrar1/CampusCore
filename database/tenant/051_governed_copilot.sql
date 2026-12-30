-- CampusCore v9 tenant migration 051: AI copilot gateway, semantic layer
-- answers, action plans, role skills library and audit (FAM-23: R-11, R-12,
-- R-13, R-14, R-25).
--
-- One branch-scoped document holds copilot settings and skill overrides. Chat
-- threads, append-only messages, action plans, append-only action events,
-- append-only audit and the idempotent operation log live in their own tables
-- with tenant and branch RLS. A plan is immutable except for its one-way
-- status transitions (prepared -> executed/rejected, executed -> undone), so a
-- prepared plan can never be rewritten to hide what was approved.
BEGIN;

CREATE TABLE school.copilot_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.copilot_threads (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    actor text NOT NULL,
    title text NOT NULL,
    language text NOT NULL DEFAULT 'en',
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX copilot_threads_actor_idx ON school.copilot_threads (tenant_id, branch_id, actor, updated_at DESC);

CREATE TABLE school.copilot_messages (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    thread_id uuid NOT NULL,
    actor text NOT NULL,
    role text NOT NULL CHECK (role IN ('user', 'assistant')),
    language text NOT NULL DEFAULT 'en',
    text text NOT NULL,
    answer jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id, thread_id) REFERENCES school.copilot_threads(tenant_id, branch_id, id)
);
CREATE INDEX copilot_messages_thread_idx ON school.copilot_messages (tenant_id, branch_id, thread_id, created_at, id);

CREATE TABLE school.copilot_plans (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    thread_id uuid NOT NULL,
    actor text NOT NULL,
    kind text NOT NULL,
    title text NOT NULL,
    summary text NOT NULL,
    targets jsonb NOT NULL DEFAULT '[]'::jsonb,
    target_count integer NOT NULL CHECK (target_count >= 0),
    status text NOT NULL DEFAULT 'prepared'
      CHECK (status IN ('prepared', 'executed', 'rejected', 'undone')),
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    approved_by text,
    decided_at timestamptz,
    undone_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id, thread_id) REFERENCES school.copilot_threads(tenant_id, branch_id, id)
);
CREATE INDEX copilot_plans_thread_idx ON school.copilot_plans (tenant_id, branch_id, thread_id);

-- A prepared plan is evidence of what the asker saw. Its payload never changes
-- and its status only moves forward. Rejected and undone plans are terminal.
CREATE FUNCTION school.copilot_plan_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.tenant_id <> OLD.tenant_id OR NEW.branch_id <> OLD.branch_id OR NEW.id <> OLD.id
     OR NEW.thread_id <> OLD.thread_id OR NEW.actor <> OLD.actor OR NEW.kind <> OLD.kind
     OR NEW.title <> OLD.title OR NEW.summary <> OLD.summary
     OR NEW.targets IS DISTINCT FROM OLD.targets OR NEW.target_count <> OLD.target_count
     OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'copilot plan payload is immutable';
  END IF;
  IF NEW.version <> OLD.version + 1 THEN
    RAISE EXCEPTION 'copilot plan version must increase by one';
  END IF;
  IF NOT ((OLD.status = 'prepared' AND NEW.status IN ('executed', 'rejected'))
          OR (OLD.status = 'executed' AND NEW.status = 'undone')) THEN
    RAISE EXCEPTION 'copilot plan cannot move from % to %', OLD.status, NEW.status;
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER copilot_plans_guard
  BEFORE UPDATE ON school.copilot_plans
  FOR EACH ROW EXECUTE FUNCTION school.copilot_plan_guard();
CREATE TRIGGER copilot_plans_no_delete
  BEFORE DELETE ON school.copilot_plans
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_plans_no_truncate
  BEFORE TRUNCATE ON school.copilot_plans
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

CREATE TABLE school.copilot_action_events (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    plan_id uuid NOT NULL,
    student_id uuid NOT NULL,
    event text NOT NULL CHECK (event IN ('queued', 'cancelled')),
    actor text NOT NULL,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id, plan_id) REFERENCES school.copilot_plans(tenant_id, branch_id, id)
);
CREATE INDEX copilot_action_events_plan_idx ON school.copilot_action_events (tenant_id, branch_id, plan_id, at);

CREATE TABLE school.copilot_audit (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id text NOT NULL,
    actor text NOT NULL,
    action text NOT NULL,
    detail text NOT NULL,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.copilot_operations (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL,
    kind text NOT NULL,
    hash text NOT NULL,
    result jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

-- Row-level security on every copilot table: tenant and branch scope only.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['copilot_state','copilot_threads','copilot_messages','copilot_plans','copilot_action_events','copilot_audit','copilot_operations']
  LOOP
    EXECUTE format('ALTER TABLE school.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE school.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY copilot_scope ON school.%I USING (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid AND (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[]))) WITH CHECK (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid AND (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[])))', t);
  END LOOP;
END $$;

-- Threads can be read and updated (updated_at, language) but never deleted.
CREATE TRIGGER copilot_threads_no_delete
  BEFORE DELETE ON school.copilot_threads
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_threads_no_truncate
  BEFORE TRUNCATE ON school.copilot_threads
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

-- Messages, action events, audit and operation rows are append-only.
CREATE TRIGGER copilot_messages_no_mutate
  BEFORE UPDATE OR DELETE ON school.copilot_messages
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_messages_no_truncate
  BEFORE TRUNCATE ON school.copilot_messages
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_action_events_no_mutate
  BEFORE UPDATE OR DELETE ON school.copilot_action_events
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_action_events_no_truncate
  BEFORE TRUNCATE ON school.copilot_action_events
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_audit_no_mutate
  BEFORE UPDATE OR DELETE ON school.copilot_audit
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_audit_no_truncate
  BEFORE TRUNCATE ON school.copilot_audit
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_operations_no_mutate
  BEFORE UPDATE OR DELETE ON school.copilot_operations
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER copilot_operations_no_truncate
  BEFORE TRUNCATE ON school.copilot_operations
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

REVOKE ALL ON school.copilot_state, school.copilot_threads, school.copilot_messages,
  school.copilot_plans, school.copilot_action_events, school.copilot_audit,
  school.copilot_operations FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.copilot_state TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.copilot_threads TO cc_api_runtime;
GRANT SELECT, INSERT ON school.copilot_messages TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.copilot_plans TO cc_api_runtime;
GRANT SELECT, INSERT ON school.copilot_action_events TO cc_api_runtime;
GRANT SELECT, INSERT ON school.copilot_audit TO cc_api_runtime;
GRANT SELECT, INSERT ON school.copilot_operations TO cc_api_runtime;

COMMIT;
