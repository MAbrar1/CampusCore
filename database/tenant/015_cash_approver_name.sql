-- CampusCore v9 tenant migration 015: the cash history reads the approver's name.
--
-- The receipt names an active tenant user as the second principal. That user may
-- hold no role in this branch, so the branch-scoped policy on school.tenant_users
-- hides the row from the auditor's read. The history could then show only a
-- shortened user id, and an auditor could not tell who approved the count.
--
-- This function returns one display name for one tenant and one user, and
-- nothing else. It does not widen the policy: a caller still cannot list the
-- tenant's users, and the tenant id is an argument, so a row of another tenant
-- never matches.
BEGIN;

CREATE OR REPLACE FUNCTION school.cash_approver_name(p_tenant uuid, p_user uuid)
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = school, pg_temp AS $f$
  SELECT display_name FROM school.tenant_users
  WHERE tenant_id = p_tenant AND id = p_user
$f$;

REVOKE ALL ON FUNCTION school.cash_approver_name(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION school.cash_approver_name(uuid, uuid) TO cc_api_runtime;

COMMIT;
