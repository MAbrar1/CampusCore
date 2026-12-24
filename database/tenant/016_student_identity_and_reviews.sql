-- CampusCore v9 tenant migration 016: student Urdu name, placement and the
-- identity review table (DAY-01, B-01 to B-04).
--
-- `preferred_name` already holds the call name. This migration adds the Urdu
-- name and the class, section and roll placement, then stores every name change
-- as a review row. The legal name changes only when a second person approves a
-- pending review; a decided review is immutable and one learner can have only
-- one pending review at a time.
BEGIN;

-- ---------------------------------------------------------------- student fields
ALTER TABLE school.students
  ADD COLUMN urdu_name text,
  ADD COLUMN academic_year text,
  ADD COLUMN class_label text,
  ADD COLUMN section_label text,
  ADD COLUMN roll_number text;

-- A roll number is unique inside one branch, year, class and section.
CREATE UNIQUE INDEX students_roll_unique
  ON school.students (tenant_id, branch_id, academic_year, class_label, section_label, roll_number)
  WHERE roll_number IS NOT NULL;

-- The full guardian rights matrix lives on the link, because the flags are
-- per learner and per guardian (for example fees for one child only).
ALTER TABLE school.student_guardians
  ADD COLUMN rights jsonb NOT NULL DEFAULT '{}'::jsonb;

-- A new guardian has no student link yet, so the old WITH CHECK rule refused
-- the guardian row before the link could be inserted. The guardian row is
-- tenant-scoped; linking it still needs a student in the caller's branch.
DROP POLICY guardians_branch_scope ON school.guardians;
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
) OR NOT EXISTS (
  SELECT 1 FROM school.student_guardians sg
  WHERE sg.tenant_id = guardians.tenant_id AND sg.guardian_id = guardians.id
));

-- ---------------------------------------------------------------- identity reviews
CREATE TABLE school.student_identity_reviews (
    id text PRIMARY KEY,
    tenant_id uuid NOT NULL,
    branch_id uuid NOT NULL,
    student_id uuid NOT NULL,
    base_revision bigint NOT NULL CHECK (base_revision > 0),
    proposed_legal_name text,
    proposed_call_name text,
    proposed_urdu_name text,
    reason text NOT NULL CHECK (length(btrim(reason)) > 0),
    requested_by text NOT NULL CHECK (length(btrim(requested_by)) > 0),
    requested_at timestamptz NOT NULL DEFAULT now(),
    state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','approved','rejected')),
    decided_by text,
    decision_reason text,
    decided_at timestamptz,
    CHECK (
      (state = 'pending' AND decided_by IS NULL AND decided_at IS NULL)
      OR (state <> 'pending' AND decided_by IS NOT NULL AND decided_at IS NOT NULL)
    ),
    CHECK (state <> 'rejected' OR length(btrim(coalesce(decision_reason, ''))) > 0),
    UNIQUE (tenant_id, id),
    FOREIGN KEY (tenant_id, branch_id) REFERENCES school.branches(tenant_id, id),
    FOREIGN KEY (tenant_id, student_id) REFERENCES school.students(tenant_id, id)
);

-- One wait at a time: two devices cannot both hold a pending review.
CREATE UNIQUE INDEX student_identity_reviews_one_pending
  ON school.student_identity_reviews (tenant_id, student_id)
  WHERE state = 'pending';

CREATE INDEX student_identity_reviews_student_idx
  ON school.student_identity_reviews (tenant_id, branch_id, student_id, requested_at DESC);

ALTER TABLE school.student_identity_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE school.student_identity_reviews FORCE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON school.student_identity_reviews
  USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid);

CREATE POLICY branch_scope ON school.student_identity_reviews AS RESTRICTIVE
  USING (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]))
  WITH CHECK (current_setting('app.tenant_admin', true) = 'true'
    OR branch_id = ANY(string_to_array(NULLIF(current_setting('app.branch_ids', true), ''), ',')::uuid[]));

-- A review can move from pending to approved or rejected exactly once. The
-- proposed names and the requester never change, and no row is deleted.
CREATE OR REPLACE FUNCTION school.student_identity_review_guard() RETURNS trigger
LANGUAGE plpgsql AS $f$
BEGIN
  IF OLD.state <> 'pending' THEN
    RAISE EXCEPTION 'a decided identity review cannot change';
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
     OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
     OR NEW.student_id IS DISTINCT FROM OLD.student_id
     OR NEW.base_revision IS DISTINCT FROM OLD.base_revision
     OR NEW.proposed_legal_name IS DISTINCT FROM OLD.proposed_legal_name
     OR NEW.proposed_call_name IS DISTINCT FROM OLD.proposed_call_name
     OR NEW.proposed_urdu_name IS DISTINCT FROM OLD.proposed_urdu_name
     OR NEW.reason IS DISTINCT FROM OLD.reason
     OR NEW.requested_by IS DISTINCT FROM OLD.requested_by
     OR NEW.requested_at IS DISTINCT FROM OLD.requested_at THEN
    RAISE EXCEPTION 'only the decision may be added to an identity review';
  END IF;
  IF NEW.state NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'the review state must be approved or rejected';
  END IF;
  RETURN NEW;
END $f$;

CREATE TRIGGER student_identity_reviews_decided_guard
  BEFORE UPDATE ON school.student_identity_reviews
  FOR EACH ROW EXECUTE FUNCTION school.student_identity_review_guard();

CREATE TRIGGER student_identity_reviews_no_delete
  BEFORE DELETE ON school.student_identity_reviews
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();

CREATE TRIGGER student_identity_reviews_no_truncate
  BEFORE TRUNCATE ON school.student_identity_reviews
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT, UPDATE ON school.student_identity_reviews TO cc_api_runtime;

COMMIT;
