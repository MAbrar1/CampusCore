-- CampusCore v9 tenant migration 054: keep copilot message order stable.
-- A question and its answer are written in one transaction with the same
-- created_at value. Without an explicit sequence, ORDER BY created_at, id
-- returned them in random UUID order. seq numbers the two messages in the same
-- turn and is assigned inside the write transaction.
BEGIN;

ALTER TABLE school.copilot_messages
    ADD COLUMN seq bigint NOT NULL DEFAULT 0;

COMMENT ON COLUMN school.copilot_messages.seq IS
    'Position of the message within its write transaction; orders messages that share created_at.';

COMMIT;
