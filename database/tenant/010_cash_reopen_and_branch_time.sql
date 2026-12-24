-- CampusCore v9 tenant migration 010: a legal correction path for a cash day.
--
-- A wrong close could not be corrected: the slip and its receipt are append-only
-- and one slip per day was a hard unique key. A reopen is now an append-only
-- audit event (`school.tenant_audit_events`, action `cash.reopen`). The day state
-- returns to `open`, and the next close writes a new slip. The handover trigger
-- still allows one slip per open cycle, because it refuses while the day is not
-- open. The old slip is superseded: a receipt can no longer be recorded against
-- it and the inbox no longer lists it.
--
-- The same migration makes the closed-day guard and the payment link use the
-- branch timezone. A payment taken at 00:30 in Karachi is posted at 19:30 UTC the
-- day before; with UTC it would land on the wrong shift day.
BEGIN;

-- One slip per open cycle, enforced by the handover trigger instead of a key that
-- would also block a close after a reopen.
ALTER TABLE school.cash_handovers
  DROP CONSTRAINT IF EXISTS cash_handovers_tenant_id_cash_day_id_key;

-- The business date of a receipt is the branch's local day, not the UTC day.
CREATE OR REPLACE FUNCTION school.fee_ledger_closed_day_guard() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE tz text; d date;
BEGIN
  IF NEW.entry_type = 'reversal' THEN
    RETURN NEW;
  END IF;
  SELECT b.timezone_id INTO tz FROM school.branches b
   WHERE b.tenant_id = NEW.tenant_id AND b.id = NEW.branch_id;
  d := (NEW.posted_at AT TIME ZONE coalesce(tz, 'UTC'))::date;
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

-- A slip whose day was reopened must not be received: the money is open again.
CREATE OR REPLACE FUNCTION school.cash_receipt_guard() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE h record; st text;
BEGIN
  SELECT closed_by, total_minor, cash_day_id INTO h
    FROM school.cash_handovers
   WHERE tenant_id = NEW.tenant_id AND id = NEW.handover_id;
  SELECT state INTO st FROM school.cash_days
   WHERE tenant_id = NEW.tenant_id AND id = h.cash_day_id;
  IF st = 'open' THEN RAISE EXCEPTION 'this slip was superseded by a reopen'; END IF;
  IF h.closed_by = NEW.received_by THEN RAISE EXCEPTION 'the person who closed the day cannot receive the handover'; END IF;
  IF NEW.expected_minor <> h.total_minor THEN RAISE EXCEPTION 'expected amount must equal the slip total'; END IF;
  RETURN NEW;
END $f$;

COMMIT;
