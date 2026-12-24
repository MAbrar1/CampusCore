-- CampusCore v9 tenant database foundation. The service sets transaction-local claims
-- from a verified access token; clients never set these values directly.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS school;

CREATE TABLE school.branches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_code text NOT NULL,
    branch_name text NOT NULL,
    timezone_id text NOT NULL,
    status text NOT NULL CHECK (status IN ('active','suspended','closed')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_code)
);

CREATE TABLE school.school_profile (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL UNIQUE,
    legal_name text NOT NULL,
    display_name text NOT NULL,
    logo_object_key text,
    primary_color char(7),
    secondary_color char(7),
    font_family text,
    default_locale text NOT NULL DEFAULT 'en',
    timezone_id text NOT NULL,
    identity_version bigint NOT NULL DEFAULT 1 CHECK (identity_version > 0),
    configured_at timestamptz NOT NULL,
    configured_by uuid NOT NULL,
    CHECK (primary_color IS NULL OR primary_color ~ '^#[0-9A-Fa-f]{6}$'),
    CHECK (secondary_color IS NULL OR secondary_color ~ '^#[0-9A-Fa-f]{6}$')
);

CREATE TABLE school.tenant_users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    subject_id text NOT NULL,
    display_name text NOT NULL,
    status text NOT NULL CHECK (status IN ('invited','active','suspended','disabled')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, subject_id)
);

CREATE TABLE school.roles (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    role_code text NOT NULL CHECK (lower(role_code) NOT IN ('super_admin') AND lower(role_code) NOT LIKE 'platform%'),
    display_label text NOT NULL,
    is_system_role boolean NOT NULL DEFAULT false,
    permissions jsonb NOT NULL DEFAULT '[]'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, role_code)
);

CREATE TABLE school.user_branch_roles (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role_id uuid NOT NULL,
    granted_by uuid NOT NULL,
    granted_at timestamptz NOT NULL DEFAULT now(),
    revoked_at timestamptz,
    PRIMARY KEY (tenant_id, branch_id, user_id, role_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, user_id) REFERENCES school.tenant_users(tenant_id, id),
    FOREIGN KEY (tenant_id, role_id) REFERENCES school.roles(tenant_id, id)
);

CREATE TABLE school.students (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    admission_number text NOT NULL,
    legal_name text NOT NULL,
    preferred_name text,
    date_of_birth date,
    b_form_enc bytea,                      -- encrypted at application layer; never plaintext
    status text NOT NULL CHECK (status IN ('applicant','active','graduated','transferred','withdrawn','archived')),
    profile_revision bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_id, admission_number),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);
CREATE INDEX students_branch_status_idx ON school.students(tenant_id, branch_id, status, legal_name);

CREATE TABLE school.staff (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    employee_number text NOT NULL,
    legal_name text NOT NULL,
    employment_status text NOT NULL CHECK (employment_status IN ('active','leave','suspended','terminated')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_id, employee_number),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.guardians (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    display_name text NOT NULL,
    phone_e164 text CHECK (phone_e164 IS NULL OR phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
    cnic_enc bytea,
    has_custody boolean NOT NULL DEFAULT true,
    contact_consent_state text NOT NULL DEFAULT 'unknown' CHECK (contact_consent_state IN ('unknown','granted','withdrawn')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id)
);

CREATE TABLE school.student_guardians (
    tenant_id uuid NOT NULL,
    student_id uuid NOT NULL,
    guardian_id uuid NOT NULL,
    relationship_code text NOT NULL,
    is_primary boolean NOT NULL DEFAULT false,
    authorised_pickup boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant_id, student_id, guardian_id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id),
    FOREIGN KEY (tenant_id, guardian_id) REFERENCES school.guardians(tenant_id, id)
);

CREATE TABLE school.class_groups (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    academic_year text NOT NULL,
    grade_label text NOT NULL,
    section_label text NOT NULL,
    status text NOT NULL CHECK (status IN ('active','archived')),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_id, academic_year, grade_label, section_label),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.attendance_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    class_group_id uuid NOT NULL,
    session_date date NOT NULL,
    session_code text NOT NULL,
    state text NOT NULL CHECK (state IN ('open','submitted','approved','reopened')),
    created_by uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, branch_id, class_group_id, session_date, session_code),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, class_group_id) REFERENCES school.class_groups(tenant_id, id)
);

CREATE TABLE school.attendance_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    session_id uuid NOT NULL,
    student_id uuid NOT NULL,
    status text NOT NULL CHECK (status IN ('present','absent','late','excused','left_early')),
    actor_user_id uuid NOT NULL,
    reason text,
    source text NOT NULL CHECK (source IN ('manual','qr','biometric_import','guardian_request','system')),
    event_at timestamptz NOT NULL,
    operation_id uuid NOT NULL,
    UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, session_id) REFERENCES school.attendance_sessions(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);
CREATE INDEX attendance_student_date_idx ON school.attendance_events(tenant_id, student_id, event_at DESC);

CREATE TABLE school.fee_ledger_entries (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    student_id uuid NOT NULL,
    entry_type text NOT NULL CHECK (entry_type IN ('charge','payment','discount','waiver','refund','reversal','adjustment')),
    amount_minor bigint NOT NULL,
    currency char(3) NOT NULL,
    reference text NOT NULL,
    idempotency_key text NOT NULL,
    actor_user_id uuid NOT NULL,
    reason text,
    reverses_entry_id uuid,
    posted_at timestamptz NOT NULL DEFAULT now(),
    CHECK (amount_minor <> 0),
    CHECK ((entry_type IN ('charge','adjustment') AND amount_minor <> 0) OR (entry_type IN ('payment','discount','waiver','refund') AND amount_minor > 0) OR entry_type = 'reversal'),
    CHECK (entry_type <> 'reversal' OR reverses_entry_id IS NOT NULL),
    UNIQUE (tenant_id, idempotency_key),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);
CREATE INDEX fee_ledger_student_date_idx ON school.fee_ledger_entries(tenant_id, student_id, posted_at DESC);

CREATE TABLE school.id_credentials (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    subject_type text NOT NULL CHECK (subject_type IN ('student','staff')),
    subject_id uuid NOT NULL,
    credential_id uuid NOT NULL UNIQUE,
    key_id text NOT NULL,
    issued_at timestamptz NOT NULL,
    expires_at timestamptz,
    revoked_at timestamptz,
    identity_version bigint NOT NULL,
    status text NOT NULL CHECK (status IN ('active','revoked','expired')),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.sync_deduplication (
    tenant_id uuid NOT NULL,
    operation_id uuid NOT NULL,
    payload_sha256 bytea NOT NULL,
    disposition text NOT NULL,
    committed_revision bigint,
    committed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, operation_id)
);


-- ===========================================================================
-- v8 additions
-- ===========================================================================
CREATE TABLE school.school_identity_versions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    version bigint NOT NULL CHECK (version > 0),
    state text NOT NULL CHECK (state IN ('draft','published','superseded')),
    payload jsonb NOT NULL,
    contrast_checked boolean NOT NULL DEFAULT false,
    logo_ownership_confirmed boolean NOT NULL DEFAULT false,
    published_by uuid, published_at timestamptz,
    UNIQUE (tenant_id, version), UNIQUE (tenant_id, id),
    CHECK (state <> 'published' OR (contrast_checked AND logo_ownership_confirmed AND published_by IS NOT NULL))
);
CREATE TABLE school.consent_records (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL,
    subject_type text NOT NULL CHECK (subject_type IN ('guardian','student','staff')),
    subject_id uuid NOT NULL,
    purpose text NOT NULL,
    policy_version text NOT NULL,
    decision text NOT NULL CHECK (decision IN ('granted','withdrawn')),
    recorded_by uuid NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX consent_subject_idx ON school.consent_records(tenant_id, subject_id, purpose, recorded_at DESC);

CREATE TABLE school.academic_years (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL,
    label text NOT NULL, starts_on date NOT NULL, ends_on date NOT NULL CHECK (ends_on > starts_on),
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, label));
CREATE TABLE school.subjects (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL,
    code text NOT NULL, name text NOT NULL, name_ur text,
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, code));
CREATE TABLE school.enrolments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    student_id uuid NOT NULL, class_group_id uuid NOT NULL, roll_number text,
    starts_on date NOT NULL, ends_on date,
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id),
    FOREIGN KEY (tenant_id, class_group_id) REFERENCES school.class_groups(tenant_id, id));
CREATE TABLE school.assessments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    class_group_id uuid NOT NULL, subject_id uuid NOT NULL, title text NOT NULL,
    max_marks_x100 integer NOT NULL CHECK (max_marks_x100 > 0),
    state text NOT NULL CHECK (state IN ('draft','moderation','published')),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, class_group_id) REFERENCES school.class_groups(tenant_id, id),
    FOREIGN KEY (tenant_id, subject_id) REFERENCES school.subjects(tenant_id, id));
CREATE TABLE school.mark_revisions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    assessment_id uuid NOT NULL, student_id uuid NOT NULL, revision integer NOT NULL CHECK (revision > 0),
    marks_x100 integer CHECK (marks_x100 >= 0), absent boolean NOT NULL DEFAULT false,
    entered_by uuid NOT NULL, change_reason text, entered_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, assessment_id, student_id, revision),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, assessment_id) REFERENCES school.assessments(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id),
    CHECK (revision = 1 OR change_reason IS NOT NULL));

CREATE TABLE school.fee_plans (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    name text NOT NULL, currency char(3) NOT NULL DEFAULT 'PKR', amount_minor bigint NOT NULL CHECK (amount_minor >= 0),
    frequency text NOT NULL CHECK (frequency IN ('monthly','term','annual','one_time')),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id));
CREATE TABLE school.invoices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    student_id uuid NOT NULL, invoice_number text NOT NULL, due_on date NOT NULL,
    total_minor bigint NOT NULL CHECK (total_minor >= 0), currency char(3) NOT NULL DEFAULT 'PKR',
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, branch_id, invoice_number),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id));
CREATE TABLE school.receipt_blocks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    device_id uuid NOT NULL, first_number bigint NOT NULL, last_number bigint NOT NULL CHECK (last_number >= first_number),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id));
-- Blocks of one branch may never overlap, so offline counters cannot collide.
CREATE EXTENSION IF NOT EXISTS btree_gist;
ALTER TABLE school.receipt_blocks ADD CONSTRAINT receipt_blocks_no_overlap
  EXCLUDE USING gist (tenant_id WITH =, branch_id WITH =, int8range(first_number, last_number, '[]') WITH &&);
CREATE TABLE school.receipts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    receipt_number bigint NOT NULL, student_id uuid NOT NULL, ledger_entry_id uuid NOT NULL,
    amount_minor bigint NOT NULL CHECK (amount_minor > 0), issued_by uuid NOT NULL, issued_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, branch_id, receipt_number),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id),
    FOREIGN KEY (tenant_id, ledger_entry_id) REFERENCES school.fee_ledger_entries(tenant_id, id));

-- Double-entry general ledger (balanced at commit, append-only).
CREATE TABLE school.ledger_accounts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL,
    code text NOT NULL, name text NOT NULL, kind text NOT NULL CHECK (kind IN ('asset','liability','income','expense','equity')),
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, code));
CREATE TABLE school.journals (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    currency char(3) NOT NULL, memo text, reverses_journal_id uuid, idempotency_key text NOT NULL,
    posted_by uuid NOT NULL, posted_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, id), UNIQUE (tenant_id, idempotency_key),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, reverses_journal_id) REFERENCES school.journals(tenant_id, id));
CREATE UNIQUE INDEX journals_one_reversal_uq ON school.journals(tenant_id, reverses_journal_id) WHERE reverses_journal_id IS NOT NULL;
CREATE TABLE school.journal_lines (
    tenant_id uuid NOT NULL, journal_id uuid NOT NULL, line_no smallint NOT NULL,
    account_id uuid NOT NULL, debit_minor bigint NOT NULL DEFAULT 0 CHECK (debit_minor >= 0),
    credit_minor bigint NOT NULL DEFAULT 0 CHECK (credit_minor >= 0),
    PRIMARY KEY (tenant_id, journal_id, line_no),
    CHECK ((debit_minor > 0) <> (credit_minor > 0)),
    FOREIGN KEY (tenant_id, journal_id) REFERENCES school.journals(tenant_id, id),
    FOREIGN KEY (tenant_id, account_id) REFERENCES school.ledger_accounts(tenant_id, id));
CREATE OR REPLACE FUNCTION school.check_journal_balanced() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE d bigint; c bigint; jid uuid; ten uuid;
BEGIN
  jid := NEW.journal_id; ten := NEW.tenant_id;
  SELECT coalesce(sum(debit_minor),0), coalesce(sum(credit_minor),0) INTO d, c
    FROM school.journal_lines WHERE tenant_id = ten AND journal_id = jid;
  IF d <> c OR d = 0 THEN RAISE EXCEPTION 'journal % is unbalanced (debit %, credit %)', jid, d, c; END IF;
  RETURN NULL;
END $f$;
CREATE CONSTRAINT TRIGGER journal_balanced AFTER INSERT ON school.journal_lines
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION school.check_journal_balanced();

CREATE TABLE school.tenant_audit_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid,
    seq bigint NOT NULL, actor_user_id uuid NOT NULL, device_id uuid, action text NOT NULL,
    target_type text NOT NULL, target_id text NOT NULL, reason text, request_id text NOT NULL,
    previous_event_hash bytea, event_hash bytea NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, seq));
CREATE OR REPLACE FUNCTION school.audit_seal() RETURNS trigger LANGUAGE plpgsql AS $f$
DECLARE last_row school.tenant_audit_events%ROWTYPE;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('tenant_audit:' || NEW.tenant_id::text));
  SELECT * INTO last_row FROM school.tenant_audit_events WHERE tenant_id = NEW.tenant_id ORDER BY seq DESC LIMIT 1;
  NEW.seq := coalesce(last_row.seq, 0) + 1;
  NEW.previous_event_hash := last_row.event_hash;
  NEW.created_at := coalesce(NEW.created_at, now());
  NEW.event_hash := digest(coalesce(NEW.previous_event_hash,'\x'::bytea) || convert_to(
    NEW.seq::text||'|'||NEW.actor_user_id::text||'|'||NEW.action||'|'||NEW.target_type||'|'||NEW.target_id||'|'||
    coalesce(NEW.reason,'')||'|'||NEW.request_id, 'UTF8'), 'sha256');
  RETURN NEW;
END $f$;
CREATE TRIGGER tenant_audit_seal BEFORE INSERT ON school.tenant_audit_events FOR EACH ROW EXECUTE FUNCTION school.audit_seal();

CREATE TABLE school.card_templates (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, name text NOT NULL,
    subject_type text NOT NULL CHECK (subject_type IN ('student','staff','visitor','event')),
    orientation text NOT NULL CHECK (orientation IN ('landscape','portrait')),
    UNIQUE (tenant_id, id));
CREATE TABLE school.card_template_versions (
    tenant_id uuid NOT NULL, template_id uuid NOT NULL, version integer NOT NULL CHECK (version > 0),
    state text NOT NULL CHECK (state IN ('draft','approved','retired')), definition jsonb NOT NULL,
    approved_by uuid, PRIMARY KEY (tenant_id, template_id, version),
    FOREIGN KEY (tenant_id, template_id) REFERENCES school.card_templates(tenant_id, id),
    CHECK (state <> 'approved' OR approved_by IS NOT NULL));
CREATE TABLE school.card_batches (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    template_id uuid NOT NULL, template_version integer NOT NULL, identity_version bigint NOT NULL,
    qr_key_id text NOT NULL, state text NOT NULL CHECK (state IN ('draft','preflight_passed','printed','cancelled')),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, template_id, template_version) REFERENCES school.card_template_versions(tenant_id, template_id, version));
CREATE TABLE school.print_jobs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    batch_id uuid NOT NULL, printer_profile text NOT NULL, calibrated_on date, state text NOT NULL,
    cost_minor bigint NOT NULL DEFAULT 0 CHECK (cost_minor >= 0), UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, batch_id) REFERENCES school.card_batches(tenant_id, id));

CREATE TABLE school.message_outbox (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid,
    channel text NOT NULL CHECK (channel IN ('push','sms','whatsapp','email','voice','inapp')),
    template_version text NOT NULL, recipient_ref uuid NOT NULL, idempotency_key text NOT NULL,
    state text NOT NULL CHECK (state IN ('queued','sent','delivered','failed','suppressed')),
    cost_minor bigint NOT NULL DEFAULT 0 CHECK (cost_minor >= 0), created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, idempotency_key));
CREATE TABLE school.usage_meter_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid,
    metric_key text NOT NULL, quantity numeric(24,8) NOT NULL CHECK (quantity >= 0), classification text NOT NULL CHECK (classification IN ('actual','estimated')),
    idempotency_key text NOT NULL, measured_at timestamptz NOT NULL, UNIQUE (tenant_id, idempotency_key));
CREATE TABLE school.data_export_jobs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, requested_by uuid NOT NULL,
    scope text NOT NULL, state text NOT NULL CHECK (state IN ('queued','running','ready','expired','failed')),
    manifest_sha256 bytea, requested_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE school.legal_holds (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, subject_type text NOT NULL,
    subject_id uuid NOT NULL, reason text NOT NULL, placed_by uuid NOT NULL, placed_at timestamptz NOT NULL DEFAULT now(), released_at timestamptz);
CREATE TABLE school.gate_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    subject_type text NOT NULL, subject_id uuid NOT NULL, direction text NOT NULL CHECK (direction IN ('in','out')),
    method text NOT NULL CHECK (method IN ('qr','rfid','biometric','manual')),
    verified_fresh boolean NOT NULL DEFAULT false, device_id uuid, event_at timestamptz NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(), operation_id uuid NOT NULL, UNIQUE (tenant_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id));
-- Restricted domains: readable only with an explicit permission in app.permissions.
CREATE TABLE school.safeguarding_cases (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    student_id uuid NOT NULL, summary_enc bytea NOT NULL, state text NOT NULL CHECK (state IN ('open','monitoring','closed')),
    opened_by uuid NOT NULL, opened_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id));
CREATE TABLE school.health_records (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), tenant_id uuid NOT NULL, branch_id uuid NOT NULL,
    student_id uuid NOT NULL, record_kind text NOT NULL, detail_enc bytea NOT NULL, consent_id uuid,
    recorded_by uuid NOT NULL, recorded_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id));

-- Canonical tenant roles. Called by the provisioning service after tenant creation.
CREATE OR REPLACE FUNCTION school.seed_system_roles(p_tenant uuid) RETURNS void LANGUAGE sql AS $f$
  INSERT INTO school.roles(tenant_id, role_code, display_label, is_system_role)
  SELECT p_tenant, c, initcap(replace(c,'_',' ')), true FROM unnest(ARRAY[
    'tenant_admin','branch_manager','principal','vice_principal','accountant','fee_cashier','admissions_officer',
    'registrar','hr_manager','teacher','librarian','transport_manager','gate_officer','wellbeing_officer',
    'store_keeper','front_desk','guardian','student','auditor']) AS c
  ON CONFLICT (tenant_id, role_code) DO NOTHING
$f$;

-- Tenant isolation on every tenant-bearing relation. Branch visibility is enforced
-- by setting app.branch_ids (comma-separated UUIDs) or app.tenant_admin='true' from
-- the trusted server transaction context. Never expose SET capability to client SQL.
DO $$
DECLARE t record;
BEGIN
  FOR t IN SELECT table_schema, table_name FROM information_schema.columns
           WHERE table_schema='school' AND column_name='tenant_id'
  LOOP
    EXECUTE format('ALTER TABLE %I.%I ENABLE ROW LEVEL SECURITY', t.table_schema, t.table_name);
    EXECUTE format('ALTER TABLE %I.%I FORCE ROW LEVEL SECURITY', t.table_schema, t.table_name);
    EXECUTE format('DROP POLICY IF EXISTS tenant_isolation ON %I.%I', t.table_schema, t.table_name);
    EXECUTE format('CREATE POLICY tenant_isolation ON %I.%I USING (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid) WITH CHECK (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid)', t.table_schema, t.table_name);
  END LOOP;
END $$;

-- Branch policy overlay; tenant admins see all branches, other users only approved scope.
DO $$
DECLARE tab text;
BEGIN
  FOREACH tab IN ARRAY ARRAY['students','staff','user_branch_roles','class_groups','attendance_sessions','attendance_events','fee_ledger_entries','id_credentials','enrolments','assessments','mark_revisions','fee_plans','invoices','receipt_blocks','receipts','journals','card_batches','print_jobs','gate_events','safeguarding_cases','health_records']
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS branch_scope ON school.%I', tab);
    EXECUTE format('CREATE POLICY branch_scope ON school.%I AS RESTRICTIVE USING (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[])) WITH CHECK (current_setting(''app.tenant_admin'', true) = ''true'' OR branch_id = ANY(string_to_array(NULLIF(current_setting(''app.branch_ids'', true), ''''), '','')::uuid[]))', tab);
  END LOOP;
END $$;

-- The branches directory itself is filtered for branch-scoped users.
CREATE POLICY branch_directory_scope ON school.branches AS RESTRICTIVE
USING (current_setting('app.tenant_admin', true) = 'true' OR id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
WITH CHECK (current_setting('app.tenant_admin', true) = 'true' OR id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- Guardians and guardian links have no branch_id column; scope them through the related student.
CREATE POLICY guardian_links_branch_scope ON school.student_guardians AS RESTRICTIVE
USING (current_setting('app.tenant_admin', true) = 'true' OR EXISTS (
  SELECT 1 FROM school.students s
  WHERE s.tenant_id = student_guardians.tenant_id AND s.id = student_guardians.student_id
    AND s.branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[])
))
WITH CHECK (current_setting('app.tenant_admin', true) = 'true' OR EXISTS (
  SELECT 1 FROM school.students s
  WHERE s.tenant_id = student_guardians.tenant_id AND s.id = student_guardians.student_id
    AND s.branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[])
));

CREATE POLICY guardians_branch_scope ON school.guardians AS RESTRICTIVE
USING (current_setting('app.tenant_admin', true) = 'true' OR EXISTS (
  SELECT 1 FROM school.student_guardians sg JOIN school.students s
    ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
  WHERE sg.tenant_id = guardians.tenant_id AND sg.guardian_id = guardians.id
    AND s.branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[])
))
WITH CHECK (current_setting('app.tenant_admin', true) = 'true' OR EXISTS (
  SELECT 1 FROM school.student_guardians sg JOIN school.students s
    ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
  WHERE sg.tenant_id = guardians.tenant_id AND sg.guardian_id = guardians.id
    AND s.branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[])
));

CREATE POLICY tenant_user_branch_scope ON school.tenant_users AS RESTRICTIVE
USING (current_setting('app.tenant_admin', true) = 'true' OR EXISTS (
  SELECT 1 FROM school.user_branch_roles ubr
  WHERE ubr.tenant_id = tenant_users.tenant_id AND ubr.user_id = tenant_users.id
    AND ubr.branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[])
))
WITH CHECK (current_setting('app.tenant_admin', true) = 'true' OR EXISTS (
  SELECT 1 FROM school.user_branch_roles ubr
  WHERE ubr.tenant_id = tenant_users.tenant_id AND ubr.user_id = tenant_users.id
    AND ubr.branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[])
));

-- Protect the financial journal from mutation. Corrections use compensating entries.
CREATE OR REPLACE FUNCTION school.reject_ledger_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'fee ledger is append-only; post a compensating entry';
END $$;
CREATE TRIGGER fee_ledger_no_update BEFORE UPDATE OR DELETE ON school.fee_ledger_entries
FOR EACH ROW EXECUTE FUNCTION school.reject_ledger_mutation();


-- Restricted domains need an explicit permission on top of tenant + branch scope.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES ('safeguarding_cases','safeguarding.read'),('health_records','health.read')) v(tab, perm) LOOP
    EXECUTE format('CREATE POLICY needs_permission ON school.%I AS RESTRICTIVE USING (string_to_array(coalesce(current_setting(''app.permissions'', true),''''), '','') @> ARRAY[%L]) WITH CHECK (string_to_array(coalesce(current_setting(''app.permissions'', true),''''), '','') @> ARRAY[%L])', r.tab, r.perm, r.perm);
  END LOOP;
END $$;

-- Append-only guards (UPDATE/DELETE and TRUNCATE).
CREATE OR REPLACE FUNCTION school.reject_mutation() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN RAISE EXCEPTION '% is append-only', TG_TABLE_NAME; END $f$;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['journals','journal_lines','receipts','consent_records','tenant_audit_events','mark_revisions','gate_events'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON school.%I FOR EACH ROW EXECUTE FUNCTION school.reject_mutation()', t||'_no_mutate', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON school.%I FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation()', t||'_no_truncate', t);
  END LOOP;
END $$;
CREATE TRIGGER fee_ledger_no_truncate BEFORE TRUNCATE ON school.fee_ledger_entries
FOR EACH STATEMENT EXECUTE FUNCTION school.reject_ledger_mutation();

-- Runtime role: not an owner, cannot bypass RLS.
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='cc_api_runtime') THEN CREATE ROLE cc_api_runtime NOLOGIN NOBYPASSRLS; END IF;
END $r$;
REVOKE ALL ON SCHEMA school FROM PUBLIC;
GRANT USAGE ON SCHEMA school TO cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA school TO cc_api_runtime;
REVOKE UPDATE ON school.fee_ledger_entries, school.journals, school.journal_lines, school.receipts, school.consent_records,
  school.tenant_audit_events, school.mark_revisions, school.gate_events FROM cc_api_runtime;

COMMIT;
