-- CampusCore v9 tenant migration 019: idempotency for marks revisions (DAY-05).
--
-- A marks publish retries with one operation id. One revision inserts one row per
-- student, so the operation id is unique per learner and revision row. The table
-- stays append-only through the existing mark_revisions guards.
BEGIN;

ALTER TABLE school.mark_revisions
  ADD COLUMN operation_id uuid;

CREATE UNIQUE INDEX mark_revisions_operation_unique
  ON school.mark_revisions (tenant_id, operation_id, student_id)
  WHERE operation_id IS NOT NULL;

COMMIT;
