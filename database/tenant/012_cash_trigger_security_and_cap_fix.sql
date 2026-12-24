-- CampusCore v9 tenant migration 012: make the cash triggers reliable under RLS.
--
-- 011 added the second-principal check and the expense cap. Two defects showed up
-- in the integration run:
--   1. The approver lookup in `cash_receipt_second_principal` ran as the API role.
--      `school.tenant_users` has a restrictive branch policy that reads
--      `school.user_branch_roles`, so a user with no branch role row was invisible
--      and a valid receipt was refused as "not an active user". The check must not
--      depend on the caller's branch scope, so the function now runs as its owner.
--   2. `cash_expense_limits` declared a PL/pgSQL variable named `active`, the same
--      name as the category column, so every insert failed with SQLSTATE 42702.
-- Both functions are replaced here; the migration is immutable once applied.
BEGIN;

CREATE OR REPLACE FUNCTION school.cash_receipt_second_principal() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = school, pg_temp AS $f$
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

-- The category lookup keeps the caller's RLS: a category is branch data. Only the
-- variable name changes, so the column and the variable can be told apart.
CREATE OR REPLACE FUNCTION school.cash_expense_limits() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE cap bigint; photo boolean; is_active boolean;
BEGIN
  IF NEW.category_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT per_entry_cap_minor, requires_photo, active
    INTO cap, photo, is_active
    FROM school.expense_categories
   WHERE tenant_id = NEW.tenant_id AND branch_id = NEW.branch_id
     AND id = NEW.category_id;
  IF NOT FOUND OR is_active = false THEN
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

COMMIT;
