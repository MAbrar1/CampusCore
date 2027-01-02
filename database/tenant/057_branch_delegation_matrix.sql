-- CampusCore v9 tenant migration 057: Branch Manager delegation matrix (MB-08).
--
-- The matrix lives in the existing tenant-scoped school.multi_branch_state
-- document, so row-level security and the tenant key from migration 043 apply
-- unchanged. This migration adds a shape guard for the stored matrix and an
-- index for tenants that have a matrix document.
BEGIN;

ALTER TABLE school.multi_branch_state
  ADD CONSTRAINT multi_branch_state_delegation_is_array
  CHECK (
    state->'delegationMatrix' IS NULL
    OR jsonb_typeof(state->'delegationMatrix') = 'array'
  );

CREATE INDEX multi_branch_state_delegation_idx
  ON school.multi_branch_state (tenant_id)
  WHERE state ? 'delegationMatrix';

COMMIT;
