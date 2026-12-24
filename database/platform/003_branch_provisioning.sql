-- CON-03: branch provisioning needs a display name and a timezone on the control-plane
-- record. The branch code alone is not enough to show a branch in the console.
BEGIN;

ALTER TABLE platform.tenant_branches
    ADD COLUMN branch_name text,
    ADD COLUMN timezone_id text NOT NULL DEFAULT 'UTC';

UPDATE platform.tenant_branches SET branch_name = branch_code WHERE branch_name IS NULL;

ALTER TABLE platform.tenant_branches ALTER COLUMN branch_name SET NOT NULL;

ALTER TABLE platform.tenant_branches
    ADD CONSTRAINT tenant_branches_name_length
    CHECK (length(trim(branch_name)) BETWEEN 2 AND 120);

ALTER TABLE platform.tenant_branches
    ADD CONSTRAINT tenant_branches_timezone_not_blank
    CHECK (length(trim(timezone_id)) >= 3);

COMMIT;
