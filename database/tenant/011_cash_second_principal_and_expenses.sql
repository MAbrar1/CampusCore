-- CampusCore v9 tenant migration 011: a verified second principal and drawer expenses.
--
-- A handover receipt used to record only the token subject. The row now names a
-- real tenant user as the approver, and a trigger proves that the user is active,
-- is the verified receiver and is not the cashier who closed the day. The
-- two-person rule therefore holds in the database, not only in the route.
--
-- Drawer expenses now use the tables from migration 002 instead of one number on
-- the close request. A category carries a per-entry cap and a photo rule; an
-- amount above the cap needs a decision from a second person. A decision can
-- never come from the person who entered the expense.
BEGIN;

-- ---------------------------------------------------------------- second principal
ALTER TABLE school.cash_handover_receipts ADD COLUMN approver_user_id uuid;

ALTER TABLE school.cash_handover_receipts
  ADD CONSTRAINT cash_handover_receipts_approver_tenant_user
  FOREIGN KEY (tenant_id, approver_user_id)
  REFERENCES school.tenant_users (tenant_id, id);

CREATE OR REPLACE FUNCTION school.cash_receipt_second_principal() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE st text; closer uuid;
BEGIN
  SELECT status INTO st FROM school.tenant_users
   WHERE tenant_id = NEW.tenant_id AND id = NEW.approver_user_id;
  IF st IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION 'the approver must be an active user of this tenant';
  END IF;
  IF NEW.approver_user_id IS DISTINCT FROM NEW.received_by THEN
    RAISE EXCEPTION 'the recorded approver must be the verified receiver';
  END IF;
  SELECT closed_by INTO closer FROM school.cash_handovers
   WHERE tenant_id = NEW.tenant_id AND id = NEW.handover_id;
  IF closer = NEW.approver_user_id THEN
    RAISE EXCEPTION 'the person who closed the day cannot approve it';
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER cash_receipt_second_principal
  BEFORE INSERT ON school.cash_handover_receipts
  FOR EACH ROW EXECUTE FUNCTION school.cash_receipt_second_principal();

-- ---------------------------------------------------------------- expense limits
-- The cap and the photo rule come from the category, not from the client. A row
-- above its cap is marked for approval whatever the request says.
CREATE OR REPLACE FUNCTION school.cash_expense_limits() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE cap bigint; photo boolean; active boolean;
BEGIN
  IF NEW.category_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT per_entry_cap_minor, requires_photo, active
    INTO cap, photo, active
    FROM school.expense_categories
   WHERE tenant_id = NEW.tenant_id AND branch_id = NEW.branch_id
     AND id = NEW.category_id;
  IF NOT FOUND OR active = false THEN
    RAISE EXCEPTION 'the expense category is not active in this branch';
  END IF;
  IF photo AND NEW.photo_file_id IS NULL THEN
    RAISE EXCEPTION 'this expense category needs a photo';
  END IF;
  IF cap IS NOT NULL AND NEW.amount_minor > cap THEN
    NEW.needs_approval := true;
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER cash_expense_limits
  BEFORE INSERT ON school.cash_expenses
  FOR EACH ROW EXECUTE FUNCTION school.cash_expense_limits();

-- A decision is a second person's act. The person who entered the expense can
-- never approve or reject it, and a rejection must say why.
CREATE OR REPLACE FUNCTION school.cash_expense_decision_guard() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE entered uuid; needs boolean;
BEGIN
  SELECT entered_by, needs_approval INTO entered, needs
    FROM school.cash_expenses
   WHERE tenant_id = NEW.tenant_id AND id = NEW.expense_id;
  IF entered = NEW.decided_by THEN
    RAISE EXCEPTION 'the person who entered the expense cannot decide it';
  END IF;
  IF needs = false THEN
    RAISE EXCEPTION 'this expense needs no decision';
  END IF;
  IF NEW.decision = 'rejected' AND length(coalesce(NEW.reason, '')) < 4 THEN
    RAISE EXCEPTION 'a rejection needs a reason';
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER cash_expense_decision_guard
  BEFORE INSERT ON school.cash_expense_decisions
  FOR EACH ROW EXECUTE FUNCTION school.cash_expense_decision_guard();

COMMIT;
