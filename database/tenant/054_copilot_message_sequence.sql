-- CampusCore v9 tenant migration 054: keep copilot message order stable.
-- A question and its answer are written in one transaction with the same
-- created_at value. Without an explicit sequence, ORDER BY created_at, id
-- returned them in random UUID order. seq is the message position in its
-- thread; it is assigned under a thread row lock inside the write transaction,
-- so every later turn sorts after the earlier turn even when the clock is
-- fixed or formatted to whole seconds.
BEGIN;

ALTER TABLE school.copilot_messages
    ADD COLUMN seq bigint NOT NULL DEFAULT 0;

COMMENT ON COLUMN school.copilot_messages.seq IS
    'Position of the message in its thread; orders messages that share created_at.';

COMMIT;
