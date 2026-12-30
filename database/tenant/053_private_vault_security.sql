-- CampusCore v9 tenant migration 053: private vault recovery envelope storage
-- and per-device key state (DAT-07 remaining gaps: recovery code rotation and
-- remote device-key wipe). Rows stay owner-keyed: no tenant-admin, branch or
-- platform role can read or change them.
BEGIN;

CREATE TABLE private_vault.vault_recovery (
    owner_user_id uuid PRIMARY KEY REFERENCES private_vault.vault_headers(owner_user_id) ON DELETE CASCADE,
    ciphertext bytea NOT NULL CHECK (length(ciphertext) > 0),
    nonce bytea NOT NULL CHECK (length(nonce) > 0),
    key_version integer NOT NULL CHECK (key_version > 0),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE private_vault.vault_devices (
    owner_user_id uuid NOT NULL REFERENCES private_vault.vault_headers(owner_user_id) ON DELETE CASCADE,
    device_id text NOT NULL CHECK (length(btrim(device_id)) BETWEEN 8 AND 200),
    device_name text NOT NULL DEFAULT '' CHECK (length(device_name) <= 200),
    state text NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'wiped')),
    created_at timestamptz NOT NULL DEFAULT now(),
    last_seen_at timestamptz NOT NULL DEFAULT now(),
    wiped_at timestamptz,
    PRIMARY KEY (owner_user_id, device_id)
);
CREATE INDEX vault_devices_owner_idx ON private_vault.vault_devices (owner_user_id, last_seen_at DESC);

ALTER TABLE private_vault.vault_recovery ENABLE ROW LEVEL SECURITY;
ALTER TABLE private_vault.vault_recovery FORCE ROW LEVEL SECURITY;
ALTER TABLE private_vault.vault_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE private_vault.vault_devices FORCE ROW LEVEL SECURITY;

CREATE POLICY owner_only ON private_vault.vault_recovery
  USING (owner_user_id = NULLIF(current_setting('app.user_id', true), '')::uuid)
  WITH CHECK (owner_user_id = NULLIF(current_setting('app.user_id', true), '')::uuid);
CREATE POLICY owner_only ON private_vault.vault_devices
  USING (owner_user_id = NULLIF(current_setting('app.user_id', true), '')::uuid)
  WITH CHECK (owner_user_id = NULLIF(current_setting('app.user_id', true), '')::uuid);

REVOKE ALL ON private_vault.vault_recovery, private_vault.vault_devices FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON private_vault.vault_recovery TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE, DELETE ON private_vault.vault_devices TO cc_api_runtime;

-- Earlier FAM-24 builds stored the recovery envelope as a normal vault record
-- with a fixed operation id. Remove that legacy row so rotated recovery codes
-- cannot be bypassed by opening an old record. New vaults use vault_recovery.
DELETE FROM private_vault.vault_records
WHERE device_operation_id = '99999999-9999-4999-8999-999999999999';

COMMIT;
