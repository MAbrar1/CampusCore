-- CON-06: a device must be bound to a branch, not only to a tenant, so a lease can carry
-- branch scope. The platform console device has no branch, so the column is nullable and
-- the application requires it for every school device kind.
BEGIN;

ALTER TABLE platform.devices
    ADD COLUMN IF NOT EXISTS branch_id uuid REFERENCES platform.tenant_branches(id);
CREATE INDEX IF NOT EXISTS devices_tenant_branch_idx ON platform.devices(tenant_id, branch_id);

-- A device may only be bound to a branch of its own tenant: the foreign key alone would
-- let a row point at another tenant's branch.
CREATE OR REPLACE FUNCTION platform.devices_branch_same_tenant() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.branch_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM platform.tenant_branches b
        WHERE b.id = NEW.branch_id AND b.tenant_id = NEW.tenant_id
    ) THEN
        RAISE EXCEPTION 'device branch must belong to the same tenant'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS devices_branch_same_tenant ON platform.devices;
CREATE TRIGGER devices_branch_same_tenant
    BEFORE INSERT OR UPDATE OF branch_id, tenant_id ON platform.devices
    FOR EACH ROW EXECUTE FUNCTION platform.devices_branch_same_tenant();

COMMIT;
