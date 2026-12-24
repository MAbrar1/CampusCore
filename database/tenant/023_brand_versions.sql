-- CampusCore v9 tenant migration 023: versioned tenant brand and append-only
-- activations (BRD-01).
--
-- Published brand versions are immutable. Rollback appends an activation row
-- that names the earlier version and the actor; it never changes history.
BEGIN;

CREATE TABLE school.brand_versions (
    tenant_id uuid NOT NULL,
    version integer NOT NULL CHECK (version >= 1),
    name_latin text NOT NULL CHECK (length(btrim(name_latin)) BETWEEN 1 AND 200),
    name_urdu text NOT NULL CHECK (length(btrim(name_urdu)) BETWEEN 1 AND 200),
    logo_url text NOT NULL CHECK (length(btrim(logo_url)) BETWEEN 1 AND 2048),
    primary_color text NOT NULL CHECK (primary_color ~ '^#[0-9A-F]{6}$'),
    receipt_footer text NOT NULL DEFAULT '',
    id_footer text NOT NULL DEFAULT '',
    published_at timestamptz NOT NULL DEFAULT now(),
    published_by text NOT NULL CHECK (length(btrim(published_by)) > 0),
    PRIMARY KEY (tenant_id, version)
);

CREATE TABLE school.brand_activations (
    tenant_id uuid NOT NULL,
    activation_seq bigint GENERATED ALWAYS AS IDENTITY,
    version integer NOT NULL,
    action text NOT NULL CHECK (action IN ('publish', 'rollback')),
    activated_at timestamptz NOT NULL DEFAULT now(),
    activated_by text NOT NULL CHECK (length(btrim(activated_by)) > 0),
    PRIMARY KEY (tenant_id, activation_seq),
    FOREIGN KEY (tenant_id, version) REFERENCES school.brand_versions(tenant_id, version)
);

CREATE INDEX brand_activations_latest_idx
  ON school.brand_activations (tenant_id, activation_seq DESC);

ALTER TABLE school.brand_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.brand_versions FORCE ROW LEVEL SECURITY;
ALTER TABLE school.brand_activations ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.brand_activations FORCE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON school.brand_versions
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY tenant_isolation ON school.brand_activations
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);

CREATE TRIGGER brand_versions_no_mutate
  BEFORE UPDATE OR DELETE ON school.brand_versions
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER brand_versions_no_truncate
  BEFORE TRUNCATE ON school.brand_versions
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER brand_activations_no_mutate
  BEFORE UPDATE OR DELETE ON school.brand_activations
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER brand_activations_no_truncate
  BEFORE TRUNCATE ON school.brand_activations
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

REVOKE ALL ON school.brand_versions, school.brand_activations FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.brand_versions TO cc_api_runtime;
GRANT SELECT, INSERT ON school.brand_activations TO cc_api_runtime;

COMMIT;
