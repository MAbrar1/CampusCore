-- CampusCore v9 platform migration 008: per-tenant crash-reporting policy.
-- A tenant with no row uses the default (allowed). The Super Admin console
-- sets allowed=false to force crash reporting off for one school. Only the
-- platform runtime roles can read or change this table.
BEGIN;

CREATE TABLE platform.crash_report_policies (
    tenant_id uuid PRIMARY KEY REFERENCES platform.tenants(id) ON DELETE CASCADE,
    allowed boolean NOT NULL DEFAULT true,
    updated_at timestamptz NOT NULL DEFAULT now()
);

REVOKE ALL ON platform.crash_report_policies FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON platform.crash_report_policies TO cc_platform_rw;
GRANT SELECT ON platform.crash_report_policies TO cc_platform_ro;

COMMIT;
