-- CampusCore v9 tenant migration 006: signed receipt number blocks (MON-04).
--
-- A device prints receipts from a block of numbers that the server alone issues and
-- signs. The signature covers the tenant, branch, device and range, so a device
-- cannot extend its own block without the signer.
--
-- Every row in this table is written by the API with a signature. The table had no
-- rows before this migration, so the column is added NOT NULL and a block can never
-- exist unsigned.
BEGIN;

ALTER TABLE school.receipt_blocks ADD COLUMN signature_key_id text NOT NULL;
ALTER TABLE school.receipt_blocks ADD COLUMN signature bytea NOT NULL;
ALTER TABLE school.receipt_blocks ADD COLUMN issued_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE school.receipt_blocks ADD CONSTRAINT receipt_blocks_signature_len
  CHECK (length(signature) = 32);
ALTER TABLE school.receipt_blocks ADD CONSTRAINT receipt_blocks_numbers_positive
  CHECK (first_number > 0);

CREATE INDEX receipt_blocks_device_idx ON school.receipt_blocks(tenant_id, branch_id, device_id);

-- Issuing a block checks that the device is enrolled in the tenant, so the API
-- role must read platform.devices. It gets no other platform access.
GRANT USAGE ON SCHEMA platform TO cc_api_runtime;
GRANT SELECT ON platform.devices TO cc_api_runtime;

COMMIT;
