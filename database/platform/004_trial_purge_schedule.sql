-- CON-04: the state machine must remember when a purge was scheduled, otherwise the
-- retention wait cannot be enforced after a restart. Additive and idempotent.
BEGIN;
ALTER TABLE platform.trials
    ADD COLUMN IF NOT EXISTS purge_scheduled_at timestamptz;
COMMIT;
