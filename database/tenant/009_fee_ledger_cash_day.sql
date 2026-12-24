-- CampusCore v9 tenant migration 009: link a payment to its cash day.
--
-- MON-06 needs expected cash for one shift, not for every counter in a branch on
-- a date. A payment therefore names the cash day that was open when it was
-- applied. The column is nullable: a payment taken before a day was opened has no
-- shift to belong to, and the close refuses until that is resolved instead of
-- guessing which day owns the money.
--
-- The composite foreign key keeps the day in the same tenant and branch as the
-- row, so a payment can never point at another branch's shift. The check keeps
-- the link on payments only: a charge, a waiver or a reversal is not cash.
BEGIN;

ALTER TABLE school.cash_days
  ADD CONSTRAINT cash_days_branch_id_key UNIQUE (tenant_id, branch_id, id);

ALTER TABLE school.fee_ledger_entries ADD COLUMN cash_day_id uuid;

ALTER TABLE school.fee_ledger_entries
  ADD CONSTRAINT fee_ledger_cash_day_same_branch
  FOREIGN KEY (tenant_id, branch_id, cash_day_id)
  REFERENCES school.cash_days (tenant_id, branch_id, id);

ALTER TABLE school.fee_ledger_entries
  ADD CONSTRAINT fee_ledger_cash_day_payment_only
  CHECK (cash_day_id IS NULL OR entry_type = 'payment');

CREATE INDEX fee_ledger_cash_day_idx
  ON school.fee_ledger_entries (tenant_id, cash_day_id)
  WHERE cash_day_id IS NOT NULL;

COMMIT;
