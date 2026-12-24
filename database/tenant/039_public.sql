-- CampusCore v9 tenant migration 039: Public website and growth
-- (FAM-16: Q-01, Q-02, Q-03, Q-04).
--
-- One branch-scoped document holds the public site profile, versioned editable
-- pages, online admission drafts and leads with document metadata, versioned
-- fee disclosure records, published result sheets (date of birth stored only as
-- a salted hash), opaque expiring lookup and credential verification tokens
-- (stored as hashes), an audit trail and an idempotent operation log. The row
-- is tenant and branch scoped with RLS and an optimistic version.
BEGIN;

CREATE TABLE school.public_state (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    state jsonb NOT NULL DEFAULT '{}'::jsonb,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    updated_by text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.public_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.public_state FORCE ROW LEVEL SECURITY;

CREATE POLICY public_state_scope ON school.public_state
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

REVOKE ALL ON school.public_state FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.public_state TO cc_api_runtime;

COMMIT;
