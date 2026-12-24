-- CampusCore v9 tenant migration 014: one idempotency key for a photo and its expense.
--
-- An expense added offline keeps its photo bytes on the device and uploads both
-- when the connection returns. A retry after a lost reply must not store the
-- photo twice, so the photo row records the same key as the expense and the
-- store returns the stored id for a repeated key.
BEGIN;

ALTER TABLE school.cash_expense_photos ADD COLUMN idempotency_key text;

ALTER TABLE school.cash_expense_photos
  ADD CONSTRAINT cash_expense_photos_idempotency
  UNIQUE (tenant_id, idempotency_key);

COMMIT;
