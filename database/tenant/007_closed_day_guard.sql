-- CampusCore v9 tenant migration 007: a closed cash day refuses a back-dated receipt.
--
-- The cash day is closed by a handover (migration 002). After that, money for that
-- business date must be corrected by a reversal or a reopen, never by a new receipt
-- that pretends to be from the closed day. The rule lives in the database so every
-- writer obeys it, including a sync operation applied by a later domain handler.
--
-- A reversal is the correction path, so it is allowed on a closed day. Without that
-- exception a cashier could close the day and then be unable to fix a mistake made
-- the same day.
--
-- The business date is the receipt's posted_at in UTC. The tenant has no timezone
-- column yet, so a receipt near local midnight can land on the neighbouring UTC day;
-- the guard errs on the side of refusing the insert.
--
-- A refusal uses SQLSTATE CC001, a code of our own, so the server can tell a closed
-- day from any other check violation without reading the message text.
BEGIN;

CREATE OR REPLACE FUNCTION school.fee_ledger_closed_day_guard() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE d date := (NEW.posted_at AT TIME ZONE 'UTC')::date;
BEGIN
  IF NEW.entry_type = 'reversal' THEN
    RETURN NEW;
  END IF;
  IF EXISTS (
    SELECT 1 FROM school.cash_days
     WHERE tenant_id = NEW.tenant_id
       AND branch_id = NEW.branch_id
       AND business_date = d
       AND state IN ('closed','received','disputed')
  ) THEN
    RAISE EXCEPTION 'cash day % is closed; a back-dated receipt is refused', d
      USING ERRCODE = 'CC001';
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER fee_ledger_closed_day
  BEFORE INSERT ON school.fee_ledger_entries
  FOR EACH ROW EXECUTE FUNCTION school.fee_ledger_closed_day_guard();

COMMIT;
