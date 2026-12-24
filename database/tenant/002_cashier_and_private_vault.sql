-- CampusCore v9 tenant migration 002: cashier day close and handover, owner draws, private finance vault.
-- Money is integer minor units. Posted rows are append-only. The private vault lives in its own schema,
-- is keyed to one user, and is not reachable through tenant-admin or platform roles.
BEGIN;

-- ---------------------------------------------------------------- cashier day, expenses, handover
CREATE TABLE school.cash_days (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    counter_code text NOT NULL,
    collector_user_id uuid NOT NULL,
    business_date date NOT NULL,
    opening_float_minor bigint NOT NULL CHECK (opening_float_minor >= 0),
    currency char(3) NOT NULL,
    state text NOT NULL DEFAULT 'open' CHECK (state IN ('open','closed','received','disputed')),
    opened_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_id, counter_code, business_date),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.expense_categories (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    name text NOT NULL,
    name_ur text,
    per_entry_cap_minor bigint CHECK (per_entry_cap_minor IS NULL OR per_entry_cap_minor > 0),
    requires_photo boolean NOT NULL DEFAULT false,
    active boolean NOT NULL DEFAULT true,
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_id, name),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.cash_expenses (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    cash_day_id uuid NOT NULL,
    category_id uuid,
    category_label text NOT NULL,
    amount_minor bigint NOT NULL CHECK (amount_minor > 0),
    currency char(3) NOT NULL,
    note text,
    needs_approval boolean NOT NULL DEFAULT false,
    photo_file_id uuid,
    entered_by uuid NOT NULL,
    entered_at timestamptz NOT NULL DEFAULT now(),
    idempotency_key text NOT NULL,
    UNIQUE (tenant_id, idempotency_key),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, cash_day_id) REFERENCES school.cash_days(tenant_id, id),
    FOREIGN KEY (tenant_id, category_id) REFERENCES school.expense_categories(tenant_id, id)
);
CREATE INDEX cash_expenses_day_idx ON school.cash_expenses(tenant_id, cash_day_id);

-- An above-limit expense is counted only after a decision row exists. Decisions are append-only too.
CREATE TABLE school.cash_expense_decisions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    expense_id uuid NOT NULL,
    decision text NOT NULL CHECK (decision IN ('approved','rejected')),
    decided_by uuid NOT NULL,
    reason text,
    decided_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, expense_id),
    FOREIGN KEY (tenant_id, expense_id) REFERENCES school.cash_expenses(tenant_id, id)
);

-- One slip per cash day, and the arithmetic is enforced by the database, not the client.
CREATE TABLE school.cash_handovers (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    cash_day_id uuid NOT NULL,
    slip_no text NOT NULL,
    opening_float_minor bigint NOT NULL CHECK (opening_float_minor >= 0),
    cash_received_minor bigint NOT NULL CHECK (cash_received_minor >= 0),
    expenses_minor bigint NOT NULL CHECK (expenses_minor >= 0),
    total_minor bigint NOT NULL CHECK (total_minor >= 0),
    currency char(3) NOT NULL,
    closed_by uuid NOT NULL,
    closed_at timestamptz NOT NULL DEFAULT now(),
    verification_code_hash bytea NOT NULL,
    idempotency_key text NOT NULL,
    CHECK (total_minor = opening_float_minor + cash_received_minor - expenses_minor),
    UNIQUE (tenant_id, cash_day_id),
    UNIQUE (tenant_id, slip_no),
    UNIQUE (tenant_id, idempotency_key),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, cash_day_id) REFERENCES school.cash_days(tenant_id, id)
);

CREATE TABLE school.cash_handover_receipts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    handover_id uuid NOT NULL,
    received_by uuid NOT NULL,
    counted_minor bigint NOT NULL CHECK (counted_minor >= 0),
    expected_minor bigint NOT NULL CHECK (expected_minor >= 0),
    variance_minor bigint GENERATED ALWAYS AS (counted_minor - expected_minor) STORED,
    outcome text NOT NULL CHECK (outcome IN ('accepted','accepted_with_variance','disputed')),
    reason text,
    received_at timestamptz NOT NULL DEFAULT now(),
    idempotency_key text NOT NULL,
    CHECK (outcome = 'accepted' AND counted_minor = expected_minor OR outcome <> 'accepted' AND length(coalesce(reason,'')) > 0),
    UNIQUE (tenant_id, handover_id),
    UNIQUE (tenant_id, idempotency_key),
    FOREIGN KEY (tenant_id, handover_id) REFERENCES school.cash_handovers(tenant_id, id)
);

CREATE OR REPLACE FUNCTION school.cash_expense_guard() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE st text;
BEGIN
  SELECT state INTO st FROM school.cash_days WHERE tenant_id = NEW.tenant_id AND id = NEW.cash_day_id;
  IF st IS DISTINCT FROM 'open' THEN RAISE EXCEPTION 'cash day is not open; request a reopen'; END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER cash_expense_day_open BEFORE INSERT ON school.cash_expenses FOR EACH ROW EXECUTE FUNCTION school.cash_expense_guard();

CREATE OR REPLACE FUNCTION school.cash_handover_after() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
  UPDATE school.cash_days SET state = 'closed' WHERE tenant_id = NEW.tenant_id AND id = NEW.cash_day_id AND state = 'open';
  IF NOT FOUND THEN RAISE EXCEPTION 'cash day is not open'; END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER cash_handover_closes_day AFTER INSERT ON school.cash_handovers FOR EACH ROW EXECUTE FUNCTION school.cash_handover_after();

CREATE OR REPLACE FUNCTION school.cash_receipt_guard() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE h record;
BEGIN
  SELECT closed_by, total_minor, cash_day_id INTO h FROM school.cash_handovers WHERE tenant_id = NEW.tenant_id AND id = NEW.handover_id;
  IF h.closed_by = NEW.received_by THEN RAISE EXCEPTION 'the person who closed the day cannot receive the handover'; END IF;
  IF NEW.expected_minor <> h.total_minor THEN RAISE EXCEPTION 'expected amount must equal the slip total'; END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER cash_receipt_distinct_person BEFORE INSERT ON school.cash_handover_receipts FOR EACH ROW EXECUTE FUNCTION school.cash_receipt_guard();

CREATE OR REPLACE FUNCTION school.cash_receipt_after() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
  UPDATE school.cash_days d SET state = CASE WHEN NEW.outcome = 'accepted' THEN 'received' ELSE 'disputed' END
   FROM school.cash_handovers h WHERE h.tenant_id = NEW.tenant_id AND h.id = NEW.handover_id AND d.tenant_id = h.tenant_id AND d.id = h.cash_day_id;
  RETURN NEW;
END $f$;
CREATE TRIGGER cash_receipt_updates_day AFTER INSERT ON school.cash_handover_receipts FOR EACH ROW EXECUTE FUNCTION school.cash_receipt_after();

-- ---------------------------------------------------------------- owner draws (the only bridge to private finance)
CREATE TABLE school.owner_draws (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    owner_user_id uuid NOT NULL,
    direction text NOT NULL CHECK (direction IN ('draw','loan_to_school','repayment')),
    amount_minor bigint NOT NULL CHECK (amount_minor > 0),
    currency char(3) NOT NULL,
    purpose text NOT NULL,
    approved_by uuid NOT NULL,
    vault_ref uuid,
    idempotency_key text NOT NULL,
    posted_at timestamptz NOT NULL DEFAULT now(),
    CHECK (approved_by <> owner_user_id),
    UNIQUE (tenant_id, idempotency_key),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

-- Tenant isolation, branch scope, permission and append-only protection for the new school tables.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['cash_days','expense_categories','cash_expenses','cash_expense_decisions','cash_handovers','cash_handover_receipts','owner_draws'] LOOP
    EXECUTE format('ALTER TABLE school.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE school.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY tenant_isolation ON school.%I USING (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid) WITH CHECK (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid)', t);
    EXECUTE format('CREATE POLICY branch_scope ON school.%I AS RESTRICTIVE USING (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[])) WITH CHECK (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[]))', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['cash_expenses','cash_expense_decisions','cash_handovers','cash_handover_receipts','owner_draws'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON school.%I FOR EACH ROW EXECUTE FUNCTION school.reject_mutation()', t||'_no_mutate', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON school.%I FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation()', t||'_no_truncate', t);
  END LOOP;
END $$;
CREATE POLICY needs_permission ON school.cash_handover_receipts AS RESTRICTIVE
  USING (string_to_array(coalesce(current_setting('app.permissions', true),''), ',') @> ARRAY['cash.receive'])
  WITH CHECK (string_to_array(coalesce(current_setting('app.permissions', true),''), ',') @> ARRAY['cash.receive']);
CREATE POLICY needs_permission ON school.owner_draws AS RESTRICTIVE
  USING (string_to_array(coalesce(current_setting('app.permissions', true),''), ',') @> ARRAY['owner_draw.read'])
  WITH CHECK (string_to_array(coalesce(current_setting('app.permissions', true),''), ',') @> ARRAY['owner_draw.post']);

GRANT SELECT, INSERT, UPDATE ON school.cash_days, school.expense_categories TO cc_api_runtime;
GRANT SELECT, INSERT ON school.cash_expenses, school.cash_expense_decisions, school.cash_handovers, school.cash_handover_receipts, school.owner_draws TO cc_api_runtime;

-- ---------------------------------------------------------------- private finance vault
-- Rows hold ciphertext produced on the owner's device with a key only the owner holds. The server cannot read amounts.
-- Access is by user id only: tenant-admin status, branch scope and platform roles do not apply and have no grants.
CREATE SCHEMA IF NOT EXISTS private_vault;
CREATE TABLE private_vault.vault_headers (
    owner_user_id uuid PRIMARY KEY,
    key_version int NOT NULL DEFAULT 1,
    wrapped_key_check bytea NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE private_vault.vault_records (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_user_id uuid NOT NULL REFERENCES private_vault.vault_headers(owner_user_id) ON DELETE CASCADE,
    record_type text NOT NULL CHECK (record_type IN ('account','income','expense','bill','budget','loan','goal','note')),
    ciphertext bytea NOT NULL,
    nonce bytea NOT NULL,
    key_version int NOT NULL,
    device_operation_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (owner_user_id, device_operation_id)
);
CREATE INDEX vault_records_owner_idx ON private_vault.vault_records(owner_user_id, created_at DESC);
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['vault_headers','vault_records'] LOOP
    EXECUTE format('ALTER TABLE private_vault.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE private_vault.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY owner_only ON private_vault.%I USING (owner_user_id = NULLIF(current_setting(''app.user_id'', true), '''')::uuid) WITH CHECK (owner_user_id = NULLIF(current_setting(''app.user_id'', true), '''')::uuid)', t);
  END LOOP;
END $$;
REVOKE ALL ON SCHEMA private_vault FROM PUBLIC;
GRANT USAGE ON SCHEMA private_vault TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE, DELETE ON private_vault.vault_headers, private_vault.vault_records TO cc_api_runtime;
-- No export job, support bundle role or platform role receives any grant on private_vault.
COMMIT;
