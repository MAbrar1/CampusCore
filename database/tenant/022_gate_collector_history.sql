-- CampusCore v9 tenant migration 022: make gate collector approvals append-only
-- history (DAY-07, D-01).
--
-- A later approval decision appends a new row instead of overwriting the earlier
-- decision. The current collector list reads the latest row per collector.
BEGIN;

ALTER TABLE school.gate_collector_approvals
  RENAME COLUMN updated_at TO recorded_at;

ALTER TABLE school.gate_collector_approvals
  ADD COLUMN event_id uuid,
  ADD COLUMN approval_seq bigint GENERATED ALWAYS AS IDENTITY;

UPDATE school.gate_collector_approvals
  SET event_id = gen_random_uuid();

ALTER TABLE school.gate_collector_approvals
  ALTER COLUMN event_id SET NOT NULL,
  ALTER COLUMN event_id SET DEFAULT gen_random_uuid();

ALTER TABLE school.gate_collector_approvals
  DROP CONSTRAINT gate_collector_approvals_pkey,
  ADD CONSTRAINT gate_collector_approvals_pkey PRIMARY KEY (tenant_id, event_id);

CREATE INDEX gate_collector_approvals_latest_idx
  ON school.gate_collector_approvals
     (tenant_id, branch_id, student_id, collector_id, approval_seq DESC);

CREATE TRIGGER gate_collector_approvals_no_mutate
  BEFORE UPDATE OR DELETE ON school.gate_collector_approvals
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();

REVOKE ALL ON school.gate_collector_approvals FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.gate_collector_approvals TO cc_api_runtime;

COMMIT;
