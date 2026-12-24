#!/usr/bin/env python3
"""Copy the local workspace schema into the Dart constant that applies it.

`packages/sync_client/lib/src/db/workspace_schema_sql.dart` is generated. Edit
`database/local/001_device_workspace.sql` and run this script; never hand-edit the
Dart file.
"""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / "database/local/001_device_workspace.sql"
TARGET = ROOT / "packages/sync_client/lib/src/db/workspace_schema_sql.dart"

HEADER = (
    "/// SQL copied verbatim from `database/local/001_device_workspace.sql`.\n"
    "/// Do not edit here; edit the SQL file and regenerate.\n"
)


def main() -> int:
    sql = SOURCE.read_text(encoding="utf-8")
    if "'''" in sql:
        print("the schema cannot contain a triple quote", file=sys.stderr)
        return 1
    body = sql if sql.endswith("\n") else sql + "\n"
    TARGET.write_text(
        HEADER + "const String kWorkspaceSchemaSql = r'''\n" + body + "''';\n",
        encoding="utf-8",
        newline="\n",
    )
    print(f"wrote {TARGET.relative_to(ROOT)} from {SOURCE.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
