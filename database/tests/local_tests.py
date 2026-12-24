"""SQLite local-workspace checks. Run: python3 tests/local_tests.py"""
import sqlite3, sys, pathlib
sql = (pathlib.Path(__file__).resolve().parents[1] / "local/001_device_workspace.sql").read_text()
db = sqlite3.connect(":memory:"); fails = 0
def check(name, ok):
    global fails; print(("PASS " if ok else "FAIL ") + name); fails += 0 if ok else 1
db.executescript(sql); db.executescript(sql)           # idempotent re-apply
check("migration is idempotent", True)
ins = "INSERT INTO outbox(operation_id,tenant_id,branch_id,actor_id,entity_type,entity_id,operation_type,base_revision,schema_version,payload_json,payload_sha256,created_at,device_sequence,idempotency_key,state) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
row = lambda op, seq, key, st="pending": (op,"t","b","a","attendance_event","e","create",0,8,"{}","h","2026-12-01T00:00:00Z",seq,key,st)
db.execute(ins, row("1",1,"k1"))
for name, r in {"duplicate device sequence": row("2",1,"k2"), "duplicate idempotency key": row("3",2,"k1"), "bad state": row("4",3,"k4","weird")}.items():
    try: db.execute(ins, r); check(name + " rejected", False)
    except sqlite3.IntegrityError: check(name + " rejected", True)
try:
    db.execute("INSERT INTO conflict_queue VALUES ('c','1','x','y','lww','{}','{}','pending_review','t',NULL)"); check("non-canonical conflict policy rejected", False)
except sqlite3.IntegrityError: check("non-canonical conflict policy rejected", True)
check("foreign keys pragma on", db.execute("PRAGMA foreign_keys").fetchone()[0] == 1)
sys.exit(1 if fails else 0)
