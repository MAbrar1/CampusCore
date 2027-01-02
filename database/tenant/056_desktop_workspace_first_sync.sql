-- CampusCore v9 tenant migration 056: Desktop Workspace first-sync API (SLC-002, DW-04).
--
-- The first-sync route runs under cc_api_runtime, which cannot read the
-- platform schema. This function exposes only the current tenant's latest
-- entitlement snapshot policy (features, permissions and plan code) under the
-- tenant context set by the trusted server transaction. No platform table is
-- granted to the runtime role.
--
-- The branch/commit index supports one branch's accepted changes in commit
-- order for the prioritized first-sync pages. No new state table is needed:
-- school.sync_inbox remains the append-only source.
BEGIN;

CREATE OR REPLACE FUNCTION school.tenant_desktop_entitlement() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, platform
AS $f$
  SELECT jsonb_build_object(
    'planCode', COALESCE(payload_json->>'planCode', ''),
    'features', COALESCE(payload_json->'features', '{}'::jsonb),
    'permissions', COALESCE(payload_json->'permissions', '[]'::jsonb)
  )
  FROM platform.entitlement_snapshots
  WHERE tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  ORDER BY version DESC
  LIMIT 1
$f$;

REVOKE ALL ON FUNCTION school.tenant_desktop_entitlement() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION school.tenant_desktop_entitlement() TO cc_api_runtime;

CREATE INDEX IF NOT EXISTS sync_inbox_branch_commit_idx
  ON school.sync_inbox (tenant_id, branch_id, disposition, commit_index);

COMMIT;
