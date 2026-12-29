-- CampusCore v9 tenant migration 049: AI copilot chat threads (FAM-23: R-11).
--
-- A thread belongs to one tenant and branch. Messages are append-only and hold
-- scrubbed question text and answer cards only; the server never stores raw
-- personal data or model prompts here.
BEGIN;

CREATE TABLE school.ai_threads (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    title text NOT NULL,
    created_by text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX ai_threads_updated_idx ON school.ai_threads (tenant_id, branch_id, updated_at DESC);

CREATE TABLE school.ai_messages (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    thread_id uuid NOT NULL,
    id uuid NOT NULL,
    role text NOT NULL CHECK (role IN ('user', 'assistant')),
    body jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id, thread_id)
      REFERENCES school.ai_threads (tenant_id, branch_id, id)
);
CREATE INDEX ai_messages_thread_idx ON school.ai_messages (tenant_id, branch_id, thread_id, created_at);

ALTER TABLE school.ai_threads ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_threads FORCE ROW LEVEL SECURITY;
CREATE POLICY ai_threads_scope ON school.ai_threads
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

ALTER TABLE school.ai_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_messages FORCE ROW LEVEL SECURITY;
CREATE POLICY ai_messages_scope ON school.ai_messages
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

CREATE TRIGGER ai_messages_no_mutate
  BEFORE UPDATE OR DELETE ON school.ai_messages
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER ai_messages_no_truncate
  BEFORE TRUNCATE ON school.ai_messages
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

REVOKE ALL ON school.ai_threads FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.ai_threads TO cc_api_runtime;

REVOKE ALL ON school.ai_messages FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.ai_messages TO cc_api_runtime;

COMMIT;
