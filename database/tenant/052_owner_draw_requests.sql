-- CampusCore v9 tenant migration 052: owner draw requests and idempotent
-- operations (FAM-24: PF-07). A draw request is school-visible only as amount,
-- direction, purpose and an opaque vault reference. It needs a second approver
-- who is not the owner. The school ledger entry and the owner_draws row are
-- posted together only after that approval.
BEGIN;

CREATE TABLE school.owner_draw_requests (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    owner_user_id uuid NOT NULL,
    requested_by uuid NOT NULL,
    direction text NOT NULL CHECK (direction IN ('draw', 'loan_to_school', 'repayment')),
    amount_minor bigint NOT NULL CHECK (amount_minor > 0),
    currency char(3) NOT NULL,
    purpose text NOT NULL CHECK (length(btrim(purpose)) BETWEEN 1 AND 500),
    vault_ref uuid NOT NULL,
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    approved_by uuid,
    decided_at timestamptz,
    revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (approved_by IS NULL OR approved_by <> owner_user_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX owner_draw_requests_branch_idx ON school.owner_draw_requests (tenant_id, branch_id, created_at DESC);

CREATE FUNCTION school.owner_draw_request_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.tenant_id <> OLD.tenant_id OR NEW.branch_id <> OLD.branch_id OR NEW.id <> OLD.id
     OR NEW.owner_user_id <> OLD.owner_user_id OR NEW.requested_by <> OLD.requested_by
     OR NEW.direction <> OLD.direction OR NEW.amount_minor <> OLD.amount_minor
     OR NEW.currency <> OLD.currency OR NEW.purpose <> OLD.purpose
     OR NEW.vault_ref <> OLD.vault_ref OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'owner draw request payload is immutable';
  END IF;
  IF OLD.status <> 'pending' OR NEW.status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'owner draw request must move from pending to approved or rejected';
  END IF;
  IF NEW.revision <> OLD.revision + 1 THEN
    RAISE EXCEPTION 'owner draw request revision must increase by one';
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER owner_draw_requests_guard
  BEFORE UPDATE ON school.owner_draw_requests
  FOR EACH ROW EXECUTE FUNCTION school.owner_draw_request_guard();
CREATE TRIGGER owner_draw_requests_no_delete
  BEFORE DELETE ON school.owner_draw_requests
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER owner_draw_requests_no_truncate
  BEFORE TRUNCATE ON school.owner_draw_requests
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

CREATE TABLE school.owner_draw_operations (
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
CREATE TRIGGER owner_draw_operations_no_mutate
  BEFORE UPDATE OR DELETE ON school.owner_draw_operations
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER owner_draw_operations_no_truncate
  BEFORE TRUNCATE ON school.owner_draw_operations
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['owner_draw_requests', 'owner_draw_operations'] LOOP
    EXECUTE format('ALTER TABLE school.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE school.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY tenant_isolation ON school.%I USING (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid) WITH CHECK (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid)', t);
    EXECUTE format('CREATE POLICY branch_scope ON school.%I AS RESTRICTIVE USING (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[])) WITH CHECK (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[]))', t);
  END LOOP;
END $$;

CREATE POLICY needs_permission ON school.owner_draw_requests AS RESTRICTIVE
  USING (string_to_array(coalesce(current_setting('app.permissions', true),''), ',') @> ARRAY['owner_draw.read'])
  WITH CHECK (string_to_array(coalesce(current_setting('app.permissions', true),''), ',') @> ARRAY['owner_draw.post']);

REVOKE ALL ON school.owner_draw_requests, school.owner_draw_operations FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON school.owner_draw_requests TO cc_api_runtime;
GRANT SELECT, INSERT ON school.owner_draw_operations TO cc_api_runtime;

COMMIT;
