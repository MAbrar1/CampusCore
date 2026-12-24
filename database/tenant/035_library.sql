-- CampusCore v9 tenant migration 035: Library and visitors
-- (FAM-12: N-01, N-02).
--
-- One branch-scoped document holds the library catalogue, append-only loans,
-- fines and reminders, the loan policy, visitor pre-registrations and visits,
-- host notices, the visitor blocklist and an idempotent operation log. Book
-- availability is derived from open loans. The row is tenant and branch
-- scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.library_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.library_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.library_state FORCE ROW LEVEL SECURITY;

CREATE POLICY library_state_scope ON school.library_state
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

REVOKE ALL ON school.library_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.library_state TO cc_api_runtime;

COMMIT;
