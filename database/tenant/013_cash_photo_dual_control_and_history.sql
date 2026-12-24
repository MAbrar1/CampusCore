-- CampusCore v9 tenant migration 013: expense photo evidence, reopen dual
-- control and the read-only history read.
--
-- Three gaps remained after MON-06:
--   1. A photo-required expense category could not be used, because no route
--      stored a photo. The photo now lives in its own append-only table and the
--      expense row points at it. The database keeps the link, so a client cannot
--      invent a file id that names no evidence.
--   2. `cash.reopen` is a high-risk action in the policy engine (DualControl).
--      The database now refuses a reopen audit event that names no second,
--      active user, or names the person who reopens. The route checks the same
--      rule first, so a caller gets a clear answer; the trigger is the authority.
--   3. An auditor needs to read a closed day, its variance and the receipt
--      approver. A new `cash.history` permission opens the receipt rows for
--      reading only; a write still needs `cash.receive`.
BEGIN;

-- ---------------------------------------------------------------- expense photos
CREATE TABLE school.cash_expense_photos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    content_type text NOT NULL CHECK (content_type IN ('image/jpeg','image/png','image/webp')),
    byte_size int NOT NULL CHECK (byte_size > 0 AND byte_size <= 5242880),
    sha256 bytea NOT NULL,
    bytes bytea NOT NULL,
    uploaded_by uuid NOT NULL,
    uploaded_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

ALTER TABLE school.cash_expense_photos ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.cash_expense_photos FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.cash_expense_photos
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.cash_expense_photos AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));
CREATE TRIGGER cash_expense_photos_no_mutate BEFORE UPDATE OR DELETE
  ON school.cash_expense_photos FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER cash_expense_photos_no_truncate BEFORE TRUNCATE
  ON school.cash_expense_photos FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
GRANT SELECT, INSERT ON school.cash_expense_photos TO cc_api_runtime;

-- A photo id on an expense must name a stored photo of the same tenant.
ALTER TABLE school.cash_expenses
  ADD CONSTRAINT cash_expenses_photo_file
  FOREIGN KEY (tenant_id, photo_file_id)
  REFERENCES school.cash_expense_photos (tenant_id, id);

-- ---------------------------------------------------------------- reopen dual control
-- The second person is stored with the reopen event. The seal function keeps the
-- existing hash input, so a verifier of an older event still matches.
ALTER TABLE school.tenant_audit_events ADD COLUMN approved_by_user_id uuid;
ALTER TABLE school.tenant_audit_events
  ADD CONSTRAINT tenant_audit_events_approver_tenant_user
  FOREIGN KEY (tenant_id, approved_by_user_id)
  REFERENCES school.tenant_users (tenant_id, id);

CREATE OR REPLACE FUNCTION school.cash_reopen_dual_control() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = school, pg_temp AS $f$
DECLARE st text;
BEGIN
  IF NEW.action <> 'cash.reopen' THEN
    RETURN NEW;
  END IF;
  IF NEW.approved_by_user_id IS NULL THEN
    RAISE EXCEPTION 'a reopen needs a second person';
  END IF;
  IF NEW.approved_by_user_id = NEW.actor_user_id THEN
    RAISE EXCEPTION 'the person who reopens cannot approve it';
  END IF;
  SELECT status INTO st FROM school.tenant_users
   WHERE tenant_id = NEW.tenant_id AND id = NEW.approved_by_user_id;
  IF st IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION 'the approver must be an active user of this tenant';
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER cash_reopen_dual_control
  BEFORE INSERT ON school.tenant_audit_events
  FOR EACH ROW EXECUTE FUNCTION school.cash_reopen_dual_control();

-- ---------------------------------------------------------------- history read
-- `cash.history` may read a receipt; only `cash.receive` may write one.
DROP POLICY needs_permission ON school.cash_handover_receipts;
CREATE POLICY needs_permission ON school.cash_handover_receipts AS RESTRICTIVE
  USING (
    string_to_array(coalesce(current_setting('app.permissions', true), ''), ',')
      @> ARRAY['cash.receive']
    OR string_to_array(coalesce(current_setting('app.permissions', true), ''), ',')
      @> ARRAY['cash.history']
  )
  WITH CHECK (
    string_to_array(coalesce(current_setting('app.permissions', true), ''), ',')
      @> ARRAY['cash.receive']
  );

COMMIT;
