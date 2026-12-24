-- CampusCore v9 tenant migration 005: voucher detail lines (MON-02).
-- A saved voucher keeps its heads and discounts, so a reprint reads the stored
-- breakdown instead of recomputing it from a plan version that may have changed.
-- The charge total stays in school.fee_ledger_entries; its unique
-- (tenant_id, idempotency_key) key is unchanged and still owns the identity.
BEGIN;

CREATE TABLE school.fee_voucher_lines (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    entry_id uuid NOT NULL,
    line_kind text NOT NULL CHECK (line_kind IN ('head','discount')),
    line_no integer NOT NULL CHECK (line_no > 0),
    code text NOT NULL,
    name text NOT NULL DEFAULT '',
    amount_minor bigint NOT NULL CHECK (amount_minor >= 0),
    currency char(3) NOT NULL,
    UNIQUE (tenant_id, entry_id, line_kind, line_no),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, entry_id) REFERENCES school.fee_ledger_entries(tenant_id, id)
);
CREATE INDEX fee_voucher_lines_entry_idx ON school.fee_voucher_lines(tenant_id, entry_id);

ALTER TABLE school.fee_voucher_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.fee_voucher_lines FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.fee_voucher_lines
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.fee_voucher_lines AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- A detail line belongs to an append-only charge, so it is append-only too.
CREATE TRIGGER fee_voucher_lines_no_mutate BEFORE UPDATE OR DELETE ON school.fee_voucher_lines
FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER fee_voucher_lines_no_truncate BEFORE TRUNCATE ON school.fee_voucher_lines
FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT ON school.fee_voucher_lines TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.fee_voucher_lines FROM cc_api_runtime;

COMMIT;
