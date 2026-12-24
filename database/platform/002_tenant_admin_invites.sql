-- CON-02: Tenant Admin invitation. An invite is a single-use, expiring token; only its
-- SHA-256 hash is stored. Tenant identity is data: no school name, address or contact
-- detail is written by this migration.
BEGIN;

CREATE TABLE platform.tenant_admin_invites (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    email_normalized text NOT NULL CHECK (
        length(email_normalized) BETWEEN 6 AND 254
        AND email_normalized = lower(email_normalized)
        AND email_normalized ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
    ),
    role_code text NOT NULL CHECK (role_code = 'tenant_admin'),
    token_hash bytea NOT NULL UNIQUE CHECK (octet_length(token_hash) = 32),
    created_by_platform_user_id uuid NOT NULL REFERENCES platform.platform_users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    accepted_at timestamptz,
    accepted_by_subject text,
    superseded_by uuid REFERENCES platform.tenant_admin_invites(id),
    CHECK (expires_at > created_at),
    CHECK (revoked_at IS NULL OR revoked_at >= created_at),
    CHECK (accepted_at IS NULL OR accepted_at >= created_at),
    CHECK (accepted_at IS NULL OR accepted_by_subject IS NOT NULL),
    -- Consumed is final: a redeemed invite cannot be revoked into a second life.
    CHECK (accepted_at IS NULL OR revoked_at IS NULL)
);

-- One live invite per address per tenant; resend revokes the previous one first.
CREATE UNIQUE INDEX tenant_admin_invites_one_pending_uq
    ON platform.tenant_admin_invites (tenant_id, email_normalized)
    WHERE accepted_at IS NULL AND revoked_at IS NULL;
CREATE INDEX tenant_admin_invites_tenant_idx
    ON platform.tenant_admin_invites (tenant_id, created_at DESC);

-- Terms are immutable. Changing the address, role or expiry is a new invite, not an edit.
CREATE OR REPLACE FUNCTION platform.tenant_admin_invite_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.tenant_id <> OLD.tenant_id
     OR NEW.email_normalized <> OLD.email_normalized
     OR NEW.role_code <> OLD.role_code
     OR NEW.token_hash <> OLD.token_hash
     OR NEW.created_by_platform_user_id <> OLD.created_by_platform_user_id
     OR NEW.created_at <> OLD.created_at
     OR NEW.expires_at <> OLD.expires_at THEN
    RAISE EXCEPTION 'invite terms are immutable; revoke and issue a new invite';
  END IF;
  IF OLD.accepted_at IS NOT NULL AND (NEW.accepted_at IS DISTINCT FROM OLD.accepted_at
     OR NEW.accepted_by_subject IS DISTINCT FROM OLD.accepted_by_subject) THEN
    RAISE EXCEPTION 'an accepted invite is final';
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER tenant_admin_invite_guard BEFORE UPDATE ON platform.tenant_admin_invites
FOR EACH ROW EXECUTE FUNCTION platform.tenant_admin_invite_guard();

-- Invites are audit evidence: withdrawal is a revocation timestamp, never a delete.
CREATE OR REPLACE FUNCTION platform.reject_invite_delete() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN RAISE EXCEPTION 'invites are audit evidence; revoke them instead of deleting'; END $f$;
CREATE TRIGGER tenant_admin_invite_no_delete BEFORE DELETE ON platform.tenant_admin_invites
FOR EACH ROW EXECUTE FUNCTION platform.reject_invite_delete();

-- Least privilege: the console write role may issue, revoke and redeem; the read role
-- may list. Neither may delete. The tenant runtime role never sees this schema.
GRANT SELECT, INSERT, UPDATE ON platform.tenant_admin_invites TO cc_platform_rw;
GRANT SELECT ON platform.tenant_admin_invites TO cc_platform_ro;

COMMIT;
