-- CampusCore v9 tenant migration 008: record how a payment was made.
--
-- MON-06 needs expected cash: the cash a shift took is the sum of its cash
-- payments, not every payment. That needs the method on the server ledger row.
-- The column is nullable because rows written before this migration have no
-- method and cannot be guessed. The NOT VALID check makes every new payment row
-- carry one without pretending the old rows are complete.
--
-- Values match the device enum: cash, bank_transfer, jazz_cash, easy_paisa, card.
BEGIN;

ALTER TABLE school.fee_ledger_entries ADD COLUMN payment_method text;

ALTER TABLE school.fee_ledger_entries ADD CONSTRAINT fee_ledger_payment_method_known
  CHECK (payment_method IS NULL OR payment_method IN
    ('cash','bank_transfer','jazz_cash','easy_paisa','card'));

ALTER TABLE school.fee_ledger_entries ADD CONSTRAINT fee_ledger_payment_needs_method
  CHECK (entry_type <> 'payment' OR payment_method IS NOT NULL) NOT VALID;

-- Expected cash reads one branch and one business day.
CREATE INDEX fee_ledger_cash_payment_day_idx
  ON school.fee_ledger_entries(tenant_id, branch_id, posted_at)
  WHERE entry_type = 'payment' AND payment_method = 'cash';

COMMIT;
