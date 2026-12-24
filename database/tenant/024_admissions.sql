-- CampusCore v9 tenant migration 024: admissions pipeline (FAM-01, A-01 to A-05).
--
-- Families share guardian data across sibling applications. Enquiries carry the
-- pipeline stage and append-only stage history. Score entries are append-only so
-- two devices keep separate rows. Pack configuration holds the admission-form
-- price and book/uniform lists per class group.
BEGIN;

-- Fee plans can name a class group directly for class-wise quotes.
ALTER TABLE school.fee_plans ADD COLUMN IF NOT EXISTS class_label text;

CREATE TABLE school.admission_families (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 200),
    phone_e164 text NOT NULL CHECK (phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
    cnic_hash text,
    address text,
    guardians jsonb NOT NULL DEFAULT '[]'::jsonb,
    created_by text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.admission_enquiries (
    id uuid PRIMARY KEY,
    reference text NOT NULL,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    child_name text NOT NULL CHECK (length(btrim(child_name)) BETWEEN 1 AND 200),
    child_name_urdu text,
    previous_school text,
    follow_up_at timestamptz,
    follow_up_note text,
    stage_entered_at timestamptz NOT NULL DEFAULT now(),
    return_token text,
    guardian_name text NOT NULL CHECK (length(btrim(guardian_name)) BETWEEN 1 AND 200),
    guardian_phone_e164 text NOT NULL CHECK (guardian_phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
    guardian_cnic_hash text,
    source text NOT NULL CHECK (source IN ('walk_in','phone','whatsapp','qr_poster','web')),
    owner_user_id text NOT NULL,
    class_label text NOT NULL,
    academic_year text,
    stage text NOT NULL DEFAULT 'enquiry'
      CHECK (stage IN ('enquiry','test','result','admission','fee_paid','lost')),
    notes text,
    family_id uuid,
    lost_reason text,
    revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
    operation_id text,
    operation_hash text,
    created_by text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, branch_id, reference),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, family_id) REFERENCES school.admission_families(tenant_id, id)
);
CREATE UNIQUE INDEX admission_enquiries_operation_unique
  ON school.admission_enquiries (tenant_id, operation_id)
  WHERE operation_id IS NOT NULL;
CREATE UNIQUE INDEX admission_enquiries_return_token_unique
  ON school.admission_enquiries (tenant_id, branch_id, return_token)
  WHERE return_token IS NOT NULL AND return_token <> '';
CREATE INDEX admission_enquiries_phone_idx
  ON school.admission_enquiries (tenant_id, branch_id, guardian_phone_e164);
CREATE INDEX admission_enquiries_stage_idx
  ON school.admission_enquiries (tenant_id, branch_id, stage);

CREATE TABLE school.admission_stage_events (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    enquiry_id uuid NOT NULL,
    from_stage text NOT NULL,
    to_stage text NOT NULL,
    reason text NOT NULL CHECK (length(btrim(reason)) > 0),
    actor_user_id text NOT NULL,
    occurred_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, enquiry_id) REFERENCES school.admission_enquiries(tenant_id, id)
);
CREATE INDEX admission_stage_events_enquiry_idx
  ON school.admission_stage_events (tenant_id, branch_id, enquiry_id, occurred_at DESC);

CREATE TABLE school.admission_scores (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    enquiry_id uuid NOT NULL,
    kind text NOT NULL CHECK (kind IN ('test','interview')),
    score_x100 integer NOT NULL CHECK (score_x100 BETWEEN 0 AND 10000),
    device_id text,
    entered_by text NOT NULL,
    operation_id text,
    entered_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, enquiry_id) REFERENCES school.admission_enquiries(tenant_id, id)
);
CREATE UNIQUE INDEX admission_scores_operation_unique
  ON school.admission_scores (tenant_id, branch_id, operation_id)
  WHERE operation_id IS NOT NULL;
CREATE INDEX admission_scores_enquiry_idx
  ON school.admission_scores (tenant_id, branch_id, enquiry_id, entered_at DESC);

CREATE TABLE school.admission_pack_configs (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    class_label text NOT NULL,
    form_price_minor bigint NOT NULL DEFAULT 0 CHECK (form_price_minor >= 0),
    currency char(3) NOT NULL DEFAULT 'PKR',
    books jsonb NOT NULL DEFAULT '[]'::jsonb,
    uniforms jsonb NOT NULL DEFAULT '[]'::jsonb,
    updated_by text,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, class_label),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

-- Row-level security: tenant plus branch scope.
ALTER TABLE school.admission_families ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.admission_families FORCE ROW LEVEL SECURITY;
ALTER TABLE school.admission_enquiries ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.admission_enquiries FORCE ROW LEVEL SECURITY;
ALTER TABLE school.admission_stage_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.admission_stage_events FORCE ROW LEVEL SECURITY;
ALTER TABLE school.admission_scores ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.admission_scores FORCE ROW LEVEL SECURITY;
ALTER TABLE school.admission_pack_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.admission_pack_configs FORCE ROW LEVEL SECURITY;

CREATE POLICY admission_families_scope ON school.admission_families
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

CREATE POLICY admission_enquiries_scope ON school.admission_enquiries
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

CREATE POLICY admission_stage_events_scope ON school.admission_stage_events
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

CREATE POLICY admission_scores_scope ON school.admission_scores
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

CREATE POLICY admission_pack_configs_scope ON school.admission_pack_configs
USING (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
)
WITH CHECK (
  tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
  AND (current_setting('app.tenant_admin', true) = 'true' OR
       branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
);

-- Append-only history and score entries.
CREATE TRIGGER admission_stage_events_no_mutate
  BEFORE UPDATE OR DELETE ON school.admission_stage_events
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_stage_events_no_truncate
  BEFORE TRUNCATE ON school.admission_stage_events
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_scores_no_mutate
  BEFORE UPDATE OR DELETE ON school.admission_scores
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_scores_no_truncate
  BEFORE TRUNCATE ON school.admission_scores
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_families_no_mutate
  BEFORE UPDATE OR DELETE ON school.admission_families
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_families_no_truncate
  BEFORE TRUNCATE ON school.admission_families
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_enquiries_no_delete
  BEFORE DELETE ON school.admission_enquiries
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER admission_enquiries_no_truncate
  BEFORE TRUNCATE ON school.admission_enquiries
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

-- Runtime grants.
REVOKE ALL ON school.admission_families, school.admission_enquiries,
  school.admission_stage_events, school.admission_scores,
  school.admission_pack_configs FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.admission_families TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.admission_enquiries TO cc_api_runtime;
GRANT SELECT, INSERT ON school.admission_stage_events TO cc_api_runtime;
GRANT SELECT, INSERT ON school.admission_scores TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.admission_pack_configs TO cc_api_runtime;
GRANT SELECT ON school.fee_plans TO cc_api_runtime;

COMMIT;
