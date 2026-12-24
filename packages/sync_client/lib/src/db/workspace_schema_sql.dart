/// SQL copied verbatim from `database/local/001_device_workspace.sql`.
/// Do not edit here; edit the SQL file and regenerate.
const String kWorkspaceSchemaSql = r'''
-- CampusCore v9 SQLite local workspace schema. Open only through an SQLCipher-qualified driver.
-- Encryption key must be supplied from OS secure storage before opening the database.
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA synchronous = FULL;

CREATE TABLE IF NOT EXISTS workspace_meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS device_identity (
  device_id TEXT PRIMARY KEY,
  tenant_id TEXT NOT NULL,
  device_kind TEXT NOT NULL,
  public_key_fingerprint TEXT NOT NULL,
  registered_at TEXT NOT NULL,
  last_trusted_server_time TEXT,
  highest_lease_sequence INTEGER NOT NULL DEFAULT 0,
  revocation_epoch INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS cached_entitlements (
  tenant_id TEXT NOT NULL,
  entitlement_key TEXT NOT NULL,
  value_json TEXT NOT NULL,
  policy_version INTEGER NOT NULL,
  signed_snapshot BLOB NOT NULL,
  expires_at TEXT NOT NULL,
  PRIMARY KEY (tenant_id, entitlement_key)
);
CREATE TABLE IF NOT EXISTS local_entities (
  tenant_id TEXT NOT NULL,
  branch_id TEXT,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  revision INTEGER NOT NULL,
  payload_json TEXT NOT NULL,
  payload_sha256 TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  tombstone INTEGER NOT NULL DEFAULT 0 CHECK (tombstone IN (0,1)),
  PRIMARY KEY (tenant_id, entity_type, entity_id)
);
CREATE INDEX IF NOT EXISTS local_entities_branch_type_idx ON local_entities(tenant_id, branch_id, entity_type);
CREATE TABLE IF NOT EXISTS outbox (
  operation_id TEXT PRIMARY KEY,
  tenant_id TEXT NOT NULL,
  branch_id TEXT NOT NULL,
  actor_id TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  operation_type TEXT NOT NULL,
  base_revision INTEGER NOT NULL,
  schema_version INTEGER NOT NULL,
  payload_json TEXT NOT NULL,
  payload_sha256 TEXT NOT NULL,
  created_at TEXT NOT NULL,
  hlc_physical_ms INTEGER NOT NULL DEFAULT 0,
  hlc_logical INTEGER NOT NULL DEFAULT 0,
  device_sequence INTEGER NOT NULL DEFAULT 0,
  idempotency_key TEXT,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  next_attempt_at TEXT,
  state TEXT NOT NULL CHECK (state IN ('pending','in_flight','accepted','applied','conflict','needs_approval','rejected','quarantined','cancelled_before_send'))
);
CREATE INDEX IF NOT EXISTS outbox_pending_idx ON outbox(state, next_attempt_at, created_at);
CREATE TABLE IF NOT EXISTS inbox_receipts (
  operation_id TEXT PRIMARY KEY,
  payload_sha256 TEXT NOT NULL,
  disposition TEXT NOT NULL,
  signed_receipt BLOB NOT NULL,
  committed_revision INTEGER,
  received_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sync_cursors (
  stream_key TEXT PRIMARY KEY,
  applied_commit_index INTEGER NOT NULL DEFAULT 0,
  snapshot_id TEXT,
  snapshot_hash TEXT,
  schema_version INTEGER NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS conflict_queue (
  conflict_id TEXT PRIMARY KEY,
  operation_id TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  policy_code TEXT NOT NULL CHECK (policy_code IN ('finance','attendance','marks','identity','role','consent','inventory','attachment','setting')),
  canonical_payload_json TEXT,
  local_payload_json TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending_review','resolved','rejected')),
  created_at TEXT NOT NULL,
  resolved_at TEXT
);
CREATE TABLE IF NOT EXISTS receipt_blocks (
  block_id TEXT PRIMARY KEY,
  branch_id TEXT NOT NULL,
  first_number INTEGER NOT NULL,
  last_number INTEGER NOT NULL,
  next_number INTEGER NOT NULL,
  signature BLOB NOT NULL,
  valid_from TEXT NOT NULL,
  valid_until TEXT NOT NULL,
  CHECK (last_number >= first_number),
  CHECK (next_number >= first_number AND next_number <= last_number + 1)
);
CREATE TABLE IF NOT EXISTS attachment_manifest (
  content_sha256 TEXT PRIMARY KEY,
  byte_length INTEGER NOT NULL,
  media_type TEXT NOT NULL,
  object_key TEXT NOT NULL,
  local_path TEXT,
  upload_state TEXT NOT NULL CHECK (upload_state IN ('local_only','queued','uploaded','verified','quarantined'))
);
CREATE TABLE IF NOT EXISTS local_audit_events (
  event_id TEXT PRIMARY KEY,
  actor_id TEXT NOT NULL,
  action TEXT NOT NULL,
  target_type TEXT NOT NULL,
  target_id TEXT NOT NULL,
  occurred_at TEXT NOT NULL,
  previous_hash TEXT,
  event_hash TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS schema_migrations (
  version INTEGER PRIMARY KEY,
  applied_at TEXT NOT NULL,
  checksum TEXT NOT NULL
);
-- One row per device: the monotonic counter used for device_sequence. Increment inside the
-- SAME transaction that writes the domain row and its outbox row (domain + outbox are atomic).
CREATE TABLE IF NOT EXISTS device_counters (
  name TEXT PRIMARY KEY,
  value INTEGER NOT NULL DEFAULT 0
);
CREATE UNIQUE INDEX IF NOT EXISTS outbox_device_seq_uq ON outbox(tenant_id, device_sequence) WHERE device_sequence > 0;
CREATE UNIQUE INDEX IF NOT EXISTS outbox_idem_uq ON outbox(tenant_id, idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS conflict_open_idx ON conflict_queue(status, created_at) WHERE status = 'pending_review';
CREATE TABLE IF NOT EXISTS local_backup_manifest (
  backup_id TEXT PRIMARY KEY,
  created_at TEXT NOT NULL,
  schema_version INTEGER NOT NULL,
  byte_length INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  restore_verified_at TEXT,
  location_kind TEXT NOT NULL CHECK (location_kind IN ('local','usb','edge','cloud'))
);
CREATE TABLE IF NOT EXISTS workspace_migration (
  migration_id TEXT PRIMARY KEY,
  from_path TEXT NOT NULL,
  to_path TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('quiescing','copying','verifying','switched','rolled_back','cleaned')),
  started_at TEXT NOT NULL,
  finished_at TEXT
);
CREATE TABLE IF NOT EXISTS print_job_local (
  job_id TEXT PRIMARY KEY,
  batch_id TEXT NOT NULL,
  template_version INTEGER NOT NULL,
  printer_profile TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('queued','preflight_failed','printing','printed','cancelled')),
  created_at TEXT NOT NULL
);
-- Receipts held for printing on this device (MON-04). The page is stored as the
-- captured PNG of the receipt layout, so a queued receipt prints without the
-- receipt screen being open. No tenant or student name is stored here beyond the
-- receipt reference; the image carries the printed detail.
CREATE TABLE IF NOT EXISTS receipt_print_job (
  job_id TEXT PRIMARY KEY,
  receipt_reference TEXT NOT NULL,
  paper TEXT NOT NULL CHECK (paper IN ('a4','a5','thermal80')),
  language TEXT NOT NULL CHECK (language IN ('english','urdu')),
  page_png BLOB NOT NULL,
  pixel_width INTEGER NOT NULL CHECK (pixel_width > 0),
  pixel_height INTEGER NOT NULL CHECK (pixel_height > 0),
  state TEXT NOT NULL CHECK (state IN ('queued','printed','failed')),
  attempts INTEGER NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS receipt_print_job_state_idx ON receipt_print_job(state, created_at);
-- The receipt number issued for one saved receipt (MON-04 review). The number still
-- comes only from advancing a signed block; this row makes a reprint of the same
-- receipt reuse its number instead of spending a second one after a restart.
CREATE TABLE IF NOT EXISTS receipt_number_issue (
  receipt_reference TEXT PRIMARY KEY,
  number INTEGER NOT NULL CHECK (number > 0),
  block_id TEXT NOT NULL,
  issued_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS model_pack_manifest (
  pack_id TEXT PRIMARY KEY,
  version TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  signature BLOB NOT NULL,
  installed_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS outage_backfill (
  backfill_id TEXT PRIMARY KEY,
  operation_id TEXT NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('paper_register','paper_receipt','phone_note')),
  original_occurred_at TEXT NOT NULL,
  entered_at TEXT NOT NULL,
  entered_by TEXT NOT NULL,
  reason TEXT NOT NULL
);
''';
