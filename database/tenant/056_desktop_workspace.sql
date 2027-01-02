-- CampusCore v9 tenant migration 056: Desktop workspace sign-in and relocation
-- reports (SLC-002: DW-04, DW-05, DW-14).
--
-- A new PC can resume one sign-in/download session per device with ordered
-- prefetch stages, progress and a size estimate. The session is mutable only
-- while active and only moves forward. Relocation reports are append-only
-- evidence: they carry no local filesystem paths and are written after the
-- device verifies the moved encrypted workspace.
BEGIN;

CREATE TABLE school.workspace_sign_in_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    device_id text NOT NULL CHECK (char_length(btrim(device_id)) BETWEEN 1 AND 128),
    actor_id uuid NOT NULL,
    role_key text NOT NULL CHECK (role_key IN ('teacher','finance','general')),
    stages jsonb NOT NULL CHECK (jsonb_typeof(stages) = 'array' AND jsonb_array_length(stages) > 0),
    stage_index integer NOT NULL DEFAULT 0 CHECK (stage_index >= 0),
    bytes_total bigint NOT NULL CHECK (bytes_total >= 0),
    bytes_done bigint NOT NULL DEFAULT 0 CHECK (bytes_done >= 0 AND bytes_done <= bytes_total),
    cursor bigint NOT NULL DEFAULT 0 CHECK (cursor >= 0),
    status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','completed')),
    revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, branch_id, device_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX workspace_sign_in_sessions_branch_idx
  ON school.workspace_sign_in_sessions (tenant_id, branch_id, updated_at, id);

CREATE TABLE school.workspace_relocations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    workspace_id text NOT NULL CHECK (char_length(btrim(workspace_id)) BETWEEN 1 AND 128),
    device_id text NOT NULL CHECK (char_length(btrim(device_id)) BETWEEN 1 AND 128),
    operation_id text NOT NULL CHECK (char_length(btrim(operation_id)) BETWEEN 1 AND 128),
    manifest_sha256 char(64) NOT NULL CHECK (manifest_sha256 ~ '^[0-9a-f]{64}$'),
    state text NOT NULL CHECK (state IN ('switched','rolled_back')),
    note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    actor_user_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX workspace_relocations_branch_idx
  ON school.workspace_relocations (tenant_id, branch_id, created_at DESC, id DESC);

-- A session may advance but never move backward, change its plan or leave a
-- terminal state. Identity columns are immutable.
CREATE FUNCTION school.workspace_sign_in_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, school AS $$
BEGIN
    IF NEW.id <> OLD.id OR NEW.tenant_id <> OLD.tenant_id OR NEW.branch_id <> OLD.branch_id
       OR NEW.device_id <> OLD.device_id OR NEW.actor_id <> OLD.actor_id
       OR NEW.role_key <> OLD.role_key OR NEW.stages <> OLD.stages
       OR NEW.bytes_total <> OLD.bytes_total OR NEW.created_at <> OLD.created_at THEN
        RAISE EXCEPTION 'workspace sign-in identity and plan are immutable' USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.status <> 'active' THEN
        RAISE EXCEPTION 'completed workspace sign-in cannot change' USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.revision <= OLD.revision THEN
        RAISE EXCEPTION 'workspace sign-in revision must increase' USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.stage_index < OLD.stage_index OR NEW.bytes_done < OLD.bytes_done OR NEW.cursor < OLD.cursor THEN
        RAISE EXCEPTION 'workspace sign-in progress cannot move backward' USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workspace_sign_in_guard
  BEFORE UPDATE ON school.workspace_sign_in_sessions
  FOR EACH ROW EXECUTE FUNCTION school.workspace_sign_in_guard();

ALTER TABLE school.workspace_sign_in_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.workspace_sign_in_sessions FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.workspace_sign_in_sessions
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.workspace_sign_in_sessions AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

ALTER TABLE school.workspace_relocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.workspace_relocations FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON school.workspace_relocations
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY branch_scope ON school.workspace_relocations AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

CREATE TRIGGER workspace_sign_in_no_delete
  BEFORE DELETE ON school.workspace_sign_in_sessions
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER workspace_sign_in_no_truncate
  BEFORE TRUNCATE ON school.workspace_sign_in_sessions
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

-- Append-only relocation evidence.
CREATE TRIGGER workspace_relocations_no_mutate
  BEFORE UPDATE OR DELETE ON school.workspace_relocations
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER workspace_relocations_no_truncate
  BEFORE TRUNCATE ON school.workspace_relocations
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT ON school.workspace_sign_in_sessions TO cc_api_runtime;
GRANT UPDATE ON school.workspace_sign_in_sessions TO cc_api_runtime;
REVOKE DELETE ON school.workspace_sign_in_sessions FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.workspace_relocations TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.workspace_relocations FROM cc_api_runtime;

COMMIT;
