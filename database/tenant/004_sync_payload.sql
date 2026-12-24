-- CampusCore v9 tenant migration 004: payloads on the sync inbox (SYN-03).
-- The pull stream must return the accepted operation's payload. The hash alone proves
-- integrity, not content. Adding the column with a default fills existing rows without
-- firing the append-only UPDATE trigger, so the inbox evidence stays intact.
BEGIN;

ALTER TABLE school.sync_inbox
  ADD COLUMN payload_json jsonb NOT NULL DEFAULT '{}'::jsonb;

COMMIT;
