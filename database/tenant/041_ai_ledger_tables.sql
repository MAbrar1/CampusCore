-- CampusCore v9 tenant migration 041: AI ledger, draft queue and operation log
-- in separate tables (FAM-17; prepares FAM-23 chat threads).
--
-- school.ai_state keeps only the branch AI configuration document (settings,
-- providers and skills). Drafts, the append-only usage ledger, the idempotent
-- operation log and the append-only audit trail move to their own branch-scoped
-- tables so a growing ledger never rewrites the configuration row.
BEGIN;

CREATE TABLE school.ai_drafts (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    skill text NOT NULL,
    requested_by text NOT NULL,
    provider_id uuid NOT NULL,
    model text NOT NULL,
    mode text NOT NULL,
    prompt text NOT NULL,
    output text NOT NULL,
    sources jsonb NOT NULL DEFAULT '[]'::jsonb,
    confidence integer NOT NULL DEFAULT 0,
    plan jsonb NOT NULL DEFAULT '[]'::jsonb,
    redaction_counts jsonb NOT NULL DEFAULT '{}'::jsonb,
    documents_read integer NOT NULL DEFAULT 0,
    injection_detected boolean NOT NULL DEFAULT false,
    training_used boolean NOT NULL DEFAULT false,
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    edited boolean NOT NULL DEFAULT false,
    edited_output text,
    reviewed_by text,
    reviewed_at timestamptz,
    review_note text,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.ai_usage (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id uuid NOT NULL,
    draft_id uuid NOT NULL,
    skill text NOT NULL,
    actor_id text NOT NULL,
    provider_id uuid NOT NULL,
    month text NOT NULL CHECK (month ~ '^[0-9]{4}-[0-9]{2}$'),
    at timestamptz NOT NULL,
    input_tokens bigint NOT NULL DEFAULT 0 CHECK (input_tokens >= 0),
    output_tokens bigint NOT NULL DEFAULT 0 CHECK (output_tokens >= 0),
    cost_minor bigint NOT NULL DEFAULT 0 CHECK (cost_minor >= 0),
    private boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id, draft_id) REFERENCES school.ai_drafts(tenant_id, branch_id, id)
);

CREATE INDEX ai_usage_month_idx ON school.ai_usage (tenant_id, branch_id, month);
CREATE INDEX ai_usage_skill_idx ON school.ai_usage (tenant_id, branch_id, month, skill);
CREATE INDEX ai_usage_actor_idx ON school.ai_usage (tenant_id, branch_id, month, actor_id);

CREATE TABLE school.ai_operations (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    operation_id text NOT NULL,
    kind text NOT NULL,
    hash text NOT NULL,
    result_id text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, operation_id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

CREATE TABLE school.ai_audit (
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    id text NOT NULL,
    actor text NOT NULL,
    action text NOT NULL,
    detail text NOT NULL,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, branch_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id)
);

-- A reviewed draft is evidence and cannot be reviewed or rewritten again.
CREATE FUNCTION school.ai_draft_review_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF OLD.status <> 'pending' THEN
    RAISE EXCEPTION 'ai draft % is already reviewed', OLD.id;
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER ai_drafts_review_guard
  BEFORE UPDATE ON school.ai_drafts
  FOR EACH ROW EXECUTE FUNCTION school.ai_draft_review_guard();
CREATE TRIGGER ai_drafts_no_delete
  BEFORE DELETE ON school.ai_drafts
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER ai_drafts_no_truncate
  BEFORE TRUNCATE ON school.ai_drafts
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

-- Usage, operation and audit rows are append-only.
CREATE TRIGGER ai_usage_no_mutate
  BEFORE UPDATE OR DELETE ON school.ai_usage
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER ai_usage_no_truncate
  BEFORE TRUNCATE ON school.ai_usage
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

CREATE TRIGGER ai_operations_no_mutate
  BEFORE UPDATE OR DELETE ON school.ai_operations
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER ai_operations_no_truncate
  BEFORE TRUNCATE ON school.ai_operations
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

CREATE TRIGGER ai_audit_no_mutate
  BEFORE UPDATE OR DELETE ON school.ai_audit
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER ai_audit_no_truncate
  BEFORE TRUNCATE ON school.ai_audit
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

-- Copy existing ledger rows out of the JSON document before stripping it.
INSERT INTO school.ai_drafts
  (tenant_id, branch_id, id, skill, requested_by, provider_id, model, mode, prompt, output,
   sources, confidence, plan, redaction_counts, documents_read, injection_detected, training_used,
   status, edited, edited_output, reviewed_by, reviewed_at, review_note, created_at)
SELECT s.tenant_id, s.branch_id, (d->>'id')::uuid, d->>'skill', d->>'requestedBy',
       (d->>'providerId')::uuid, d->>'model', d->>'mode', COALESCE(d->>'prompt', ''), COALESCE(d->>'output', ''),
       COALESCE(d->'sources', '[]'::jsonb), COALESCE((d->>'confidence')::integer, 0),
       COALESCE(d->'plan', '[]'::jsonb), COALESCE(d->'redactionCounts', '{}'::jsonb),
       COALESCE((d->>'documentsRead')::integer, 0), COALESCE((d->>'injectionDetected')::boolean, false),
       COALESCE((d->>'trainingUsed')::boolean, false), COALESCE(d->>'status', 'pending'),
       COALESCE((d->>'edited')::boolean, false), NULLIF(d->>'editedOutput', ''),
       NULLIF(d->>'reviewedBy', ''), NULLIF(d->>'reviewedAt', '')::timestamptz,
       NULLIF(d->>'reviewNote', ''), COALESCE((d->>'createdAt')::timestamptz, s.updated_at)
FROM school.ai_state s
CROSS JOIN LATERAL jsonb_array_elements(
  CASE WHEN jsonb_typeof(s.state->'drafts') = 'array' THEN s.state->'drafts' ELSE '[]'::jsonb END
) AS d
WHERE (d->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';

INSERT INTO school.ai_usage
  (tenant_id, branch_id, id, draft_id, skill, actor_id, provider_id, month, at,
   input_tokens, output_tokens, cost_minor, private)
SELECT s.tenant_id, s.branch_id, (u->>'id')::uuid, (u->>'draftId')::uuid, u->>'skill', u->>'actorId',
       (u->>'providerId')::uuid, u->>'month', COALESCE((u->>'at')::timestamptz, s.updated_at),
       COALESCE((u->>'inputTokens')::bigint, 0), COALESCE((u->>'outputTokens')::bigint, 0),
       COALESCE((u->>'costMinor')::bigint, 0), COALESCE((u->>'private')::boolean, false)
FROM school.ai_state s
CROSS JOIN LATERAL jsonb_array_elements(
  CASE WHEN jsonb_typeof(s.state->'usage') = 'array' THEN s.state->'usage' ELSE '[]'::jsonb END
) AS u
WHERE (u->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  AND (u->>'draftId') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  AND EXISTS (
    SELECT 1 FROM school.ai_drafts d
    WHERE d.tenant_id = s.tenant_id AND d.branch_id = s.branch_id AND d.id = (u->>'draftId')::uuid
  );

INSERT INTO school.ai_operations (tenant_id, branch_id, operation_id, kind, hash, result_id, created_at)
SELECT s.tenant_id, s.branch_id, op.key, op.value->>'kind', op.value->>'hash', op.value->>'resultId', s.updated_at
FROM school.ai_state s
CROSS JOIN LATERAL jsonb_each(
  CASE WHEN jsonb_typeof(s.state->'operations') = 'object' THEN s.state->'operations' ELSE '{}'::jsonb END
) AS op;

INSERT INTO school.ai_audit (tenant_id, branch_id, id, actor, action, detail, at)
SELECT s.tenant_id, s.branch_id, COALESCE(a->>'id', gen_random_uuid()::text),
       COALESCE(a->>'actor', ''), COALESCE(a->>'action', ''), COALESCE(a->>'detail', ''),
       COALESCE((a->>'at')::timestamptz, s.updated_at)
FROM school.ai_state s
CROSS JOIN LATERAL jsonb_array_elements(
  CASE WHEN jsonb_typeof(s.state->'audit') = 'array' THEN s.state->'audit' ELSE '[]'::jsonb END
) AS a;

UPDATE school.ai_state
SET state = jsonb_build_object(
      'settings', COALESCE(CASE WHEN jsonb_typeof(state->'settings') = 'object' THEN state->'settings' ELSE '{}'::jsonb END, '{}'::jsonb),
      'providers', COALESCE(CASE WHEN jsonb_typeof(state->'providers') = 'array' THEN state->'providers' ELSE '[]'::jsonb END, '[]'::jsonb),
      'skills', COALESCE(CASE WHEN jsonb_typeof(state->'skills') = 'array' THEN state->'skills' ELSE '[]'::jsonb END, '[]'::jsonb)
    ),
    updated_at = now();

-- Row level security: each table is tenant and branch scoped.
ALTER TABLE school.ai_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_drafts FORCE ROW LEVEL SECURITY;
CREATE POLICY ai_drafts_scope ON school.ai_drafts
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

ALTER TABLE school.ai_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_usage FORCE ROW LEVEL SECURITY;
CREATE POLICY ai_usage_scope ON school.ai_usage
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

ALTER TABLE school.ai_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_operations FORCE ROW LEVEL SECURITY;
CREATE POLICY ai_operations_scope ON school.ai_operations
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

ALTER TABLE school.ai_audit ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.ai_audit FORCE ROW LEVEL SECURITY;
CREATE POLICY ai_audit_scope ON school.ai_audit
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

-- Runtime privileges: drafts allow one conditional review update; usage,
-- operations and audit are insert-only.
REVOKE ALL ON school.ai_drafts FROM cc_api_runtime;
GRANT SELECT, INSERT, UPDATE ON school.ai_drafts TO cc_api_runtime;

REVOKE ALL ON school.ai_usage FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.ai_usage TO cc_api_runtime;

REVOKE ALL ON school.ai_operations FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.ai_operations TO cc_api_runtime;

REVOKE ALL ON school.ai_audit FROM cc_api_runtime;
GRANT SELECT, INSERT ON school.ai_audit TO cc_api_runtime;

COMMIT;
