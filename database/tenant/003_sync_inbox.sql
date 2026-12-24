-- CampusCore v9 tenant migration 003: durable sync inbox (SYN-02).
-- One row per operation id, written once after the conflict decision. The row is the
-- acknowledgement: a replay is answered from it, so the effect is applied at most once.
-- Device sequence, entity revision and commit index are derived from accepted rows, so
-- there is no second mutable counter that can drift from the evidence.
BEGIN;

CREATE TABLE school.sync_inbox (
    tenant_id uuid NOT NULL,
    operation_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    device_id uuid NOT NULL,
    device_sequence bigint NOT NULL DEFAULT 0 CHECK (device_sequence >= 0),
    actor_id text NOT NULL CHECK (length(btrim(actor_id)) > 0),
    entity_type text NOT NULL CHECK (length(btrim(entity_type)) > 0),
    entity_id text NOT NULL CHECK (length(btrim(entity_id)) > 0),
    operation_type text NOT NULL CHECK (operation_type IN ('create','update','append','tombstone')),
    payload_sha256 bytea NOT NULL CHECK (octet_length(payload_sha256) = 32),
    disposition text NOT NULL CHECK (disposition IN ('ACCEPTED','DUPLICATE','REJECTED','CONFLICT','NEEDS_APPROVAL','RETRY')),
    error_code text,
    revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
    commit_index bigint NOT NULL DEFAULT 0 CHECK (commit_index >= 0),
    committed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, operation_id),
    CHECK (disposition <> 'RETRY')
);
-- A device sequence is claimed once. Refused operations store 0, so a corrected retry
-- can still use the sequence the client reserved.
CREATE UNIQUE INDEX sync_inbox_device_sequence_uq
    ON school.sync_inbox(tenant_id, device_id, device_sequence)
    WHERE device_sequence > 0;
CREATE INDEX sync_inbox_commit_idx ON school.sync_inbox(tenant_id, commit_index);
CREATE INDEX sync_inbox_entity_idx ON school.sync_inbox(tenant_id, entity_type, entity_id);

-- Tenant isolation and branch scope, the same rules as every other school table.
ALTER TABLE school.sync_inbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.sync_inbox FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.sync_inbox
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.sync_inbox AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- The inbox is evidence: it is appended, never edited or deleted.
CREATE TRIGGER sync_inbox_no_mutate BEFORE UPDATE OR DELETE ON school.sync_inbox
FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER sync_inbox_no_truncate BEFORE TRUNCATE ON school.sync_inbox
FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT ON school.sync_inbox TO cc_api_runtime;

COMMIT;
