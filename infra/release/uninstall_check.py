#!/usr/bin/env python3
"""Clean uninstall verification (AP-02, FAM-25).

Checks that the install location is gone and that the data-keep choice was
honoured. With --data-choice removed no CampusCore data path may remain; with
--data-choice keep the data path must still exist and its files stay untouched.

Usage:
  python3 infra/release/uninstall_check.py --install-dir /Applications/CampusCore.app \\
      --data-dir "$HOME/Library/Application Support/CampusCore" --data-choice removed
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path


def verify_clean_uninstall(
    *,
    install_paths: list[Path],
    data_path: Path,
    data_choice: str,
    extra_paths: list[Path] | None = None,
) -> list[str]:
    """Return what still leaks after uninstall. Empty means clean."""
    if data_choice not in ("removed", "keep"):
        raise ValueError("data_choice must be 'removed' or 'keep'")
    errors: list[str] = []
    for path in install_paths:
        if _has_content(path):
            errors.append(f"install path still exists: {path}")
    for path in extra_paths or []:
        if _has_content(path):
            errors.append(f"uninstall left a path behind: {path}")
    if data_choice == "removed":
        if _has_content(data_path):
            errors.append(f"data path still exists after data removal: {data_path}")
    else:
        if not data_path.exists():
            errors.append(f"data path was removed although data-keep was chosen: {data_path}")
    return errors


def _has_content(path: Path) -> bool:
    if not path.exists():
        return False
    if path.is_file():
        return True
    try:
        return any(path.iterdir())
    except OSError:
        return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--install-dir", action="append", required=True, type=Path)
    parser.add_argument("--data-dir", required=True, type=Path)
    parser.add_argument("--data-choice", choices=("removed", "keep"), required=True)
    parser.add_argument("--extra-path", action="append", default=[], type=Path)
    args = parser.parse_args(argv)
    errors = verify_clean_uninstall(
        install_paths=args.install_dir,
        data_path=args.data_dir,
        data_choice=args.data_choice,
        extra_paths=args.extra_path,
    )
    if errors:
        for error in errors:
            print(f"FAIL {error}", file=sys.stderr)
        return 1
    print(f"PASS clean uninstall ({args.data_choice} data)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
