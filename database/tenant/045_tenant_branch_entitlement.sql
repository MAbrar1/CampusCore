-- FAM-20 review: the multi-branch API runs under cc_api_runtime, which has no
-- access to the platform schema. This function exposes only the current
-- tenant's branch-limit entitlement value (branches or branch_quota) to that
-- role, under the tenant context set by the trusted server transaction.
BEGIN;

CREATE OR REPLACE FUNCTION school.tenant_branch_entitlement() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, platform
AS $f$
  SELECT value_json
  FROM platform.tenant_entitlements
  WHERE tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
    AND entitlement_key IN ('branches', 'branch_quota')
  ORDER BY entitlement_key
  LIMIT 1
$f$;

REVOKE ALL ON FUNCTION school.tenant_branch_entitlement() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION school.tenant_branch_entitlement() TO cc_api_runtime;

COMMIT;
