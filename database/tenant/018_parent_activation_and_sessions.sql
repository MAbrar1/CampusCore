-- CampusCore v9 tenant migration 018: parent activation codes and sessions
-- (DAY-04 parent app server source).
--
-- Activation happens before a tenant or branch is known, so these two lookup
-- tables are not under row-level security. They hold only SHA-256 hashes of the
-- activation code, PIN and session token, never the secrets. Every lookup uses
-- the exact hash; a caller cannot list or guess another guardian's row.
-- After activation, every home query runs with tenant and branch context under
-- the normal row-level security policies.
BEGIN;

CREATE TABLE school.parent_activation_codes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    guardian_id uuid NOT NULL,
    school_code text NOT NULL CHECK (length(btrim(school_code)) > 0),
    code_sha256 bytea NOT NULL CHECK (octet_length(code_sha256) = 32),
    pin_sha256 bytea NOT NULL CHECK (octet_length(pin_sha256) = 32),
    expires_at timestamptz NOT NULL,
    used_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, guardian_id) REFERENCES school.guardians(tenant_id, id)
);

CREATE UNIQUE INDEX parent_activation_codes_lookup
  ON school.parent_activation_codes (lower(btrim(school_code)), code_sha256);
CREATE INDEX parent_activation_codes_guardian_idx
  ON school.parent_activation_codes (tenant_id, guardian_id, created_at DESC);

CREATE TABLE school.parent_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    guardian_id uuid NOT NULL,
    token_sha256 bytea NOT NULL UNIQUE CHECK (octet_length(token_sha256) = 32),
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, guardian_id) REFERENCES school.guardians(tenant_id, id)
);

CREATE INDEX parent_sessions_guardian_idx
  ON school.parent_sessions (tenant_id, guardian_id, expires_at DESC);

GRANT SELECT, UPDATE ON school.parent_activation_codes TO cc_api_runtime;
GRANT SELECT, INSERT ON school.parent_sessions TO cc_api_runtime;
REVOKE DELETE ON school.parent_activation_codes FROM cc_api_runtime;
REVOKE UPDATE, DELETE ON school.parent_sessions FROM cc_api_runtime;

COMMIT;
