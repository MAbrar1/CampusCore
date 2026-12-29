-- CampusCore v9 tenant migration 050: stable order for AI copilot messages (FAM-23).
--
-- Two messages of one turn can share the same created_at second. A per-thread
-- sequence number keeps the user question before its assistant answer.
BEGIN;

ALTER TABLE school.ai_messages ADD COLUMN seq bigint NOT NULL DEFAULT 0;

COMMIT;
