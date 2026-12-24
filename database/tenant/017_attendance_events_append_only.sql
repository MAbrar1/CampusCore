-- CampusCore v9 tenant migration 017: attendance events are append-only (DAY-03).
--
-- A mark never overwrites an earlier mark. A correction or a second teacher's
-- submission adds a new event. The database refuses UPDATE, DELETE and TRUNCATE
-- on events, and the runtime role keeps only SELECT and INSERT on events.
-- Sessions stay updatable so a repeated roll call reuses one session row.
BEGIN;

CREATE TRIGGER attendance_events_no_mutate
  BEFORE UPDATE OR DELETE ON school.attendance_events
  FOR EACH ROW EXECUTE FUNCTION school.reject_mutation();
CREATE TRIGGER attendance_events_no_truncate
  BEFORE TRUNCATE ON school.attendance_events
  FOR EACH STATEMENT EXECUTE FUNCTION school.reject_mutation();

GRANT SELECT, INSERT ON school.attendance_events TO cc_api_runtime;
REVOKE UPDATE, DELETE ON school.attendance_events FROM cc_api_runtime;

GRANT SELECT, INSERT, UPDATE ON school.attendance_sessions TO cc_api_runtime;
REVOKE DELETE ON school.attendance_sessions FROM cc_api_runtime;

COMMIT;
