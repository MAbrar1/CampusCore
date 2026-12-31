#!/usr/bin/env python3
"""Release signing gate (AP-01, FAM-25).

The pipeline refuses to build or publish an unsigned MSIX or an unsigned or
un-notarised macOS artefact. Signing keys are read only from CI secrets in the
environment; no key, certificate or password is stored in the repository.

Usage:
  python3 infra/release/release_gate.py --check-env --platform windows-msix
  python3 infra/release/release_gate.py --check-evidence /tmp/evidence.json --platform macos
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Mapping

REQUIRED_SECRETS: dict[str, tuple[str, ...]] = {
    "windows-msix": (
        "WINDOWS_CERTIFICATE_PFX_BASE64",
        "WINDOWS_CERTIFICATE_PASSWORD",
    ),
    "macos": (
        "MACOS_CERTIFICATE_P12_BASE64",
        "MACOS_CERTIFICATE_PASSWORD",
        "MACOS_KEYCHAIN_PASSWORD",
        "APPLE_ID",
        "APPLE_TEAM_ID",
        "APPLE_APP_SPECIFIC_PASSWORD",
    ),
}

ACCEPTED_SIGNATURE_VALUES = {"valid", "signed", "verified"}


def missing_signing_secrets(
    platform: str, env: Mapping[str, str] | None = None
) -> list[str]:
    if platform not in REQUIRED_SECRETS:
        raise ValueError(f"unknown platform: {platform}")
    source = os.environ if env is None else env
    return [
        name
        for name in REQUIRED_SECRETS[platform]
        if not str(source.get(name, "")).strip()
    ]


def verify_evidence(platform: str, evidence: Mapping[str, object]) -> list[str]:
    """Return reasons an artefact must be refused. Empty means it may publish."""
    errors: list[str] = []
    recorded_platform = str(evidence.get("platform", "")).strip()
    if recorded_platform != platform:
        errors.append(
            f"evidence platform {recorded_platform!r} does not match {platform!r}"
        )
    artefact = str(evidence.get("artefact", "")).strip()
    if not artefact:
        errors.append("artefact path is missing")
    signature = str(evidence.get("signature", "")).strip().lower()
    if signature not in ACCEPTED_SIGNATURE_VALUES:
        errors.append("artefact is unsigned or its signature is not valid")
    if platform == "macos":
        if evidence.get("notarized") is not True:
            errors.append("macOS artefact is not notarised")
        if evidence.get("stapled") is not True:
            errors.append("macOS notarisation ticket is not stapled")
    return errors


def assert_signed(platform: str, env: Mapping[str, str] | None = None) -> None:
    missing = missing_signing_secrets(platform, env)
    if missing:
        raise SystemExit(
            "REFUSED: unsigned artefact. Missing CI signing secret(s): "
            + ", ".join(missing)
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", required=True, choices=sorted(REQUIRED_SECRETS))
    parser.add_argument("--check-env", action="store_true")
    parser.add_argument("--check-evidence", type=Path)
    args = parser.parse_args(argv)

    if args.check_env:
        try:
            assert_signed(args.platform)
        except SystemExit as exc:
            print(str(exc), file=sys.stderr)
            return 2
        print(f"PASS signing secrets are present for {args.platform}")
        return 0

    if args.check_evidence:
        try:
            evidence = json.loads(args.check_evidence.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            print(f"REFUSED: unsigned artefact. Evidence unreadable: {exc}", file=sys.stderr)
            return 2
        if not isinstance(evidence, dict):
            print("REFUSED: unsigned artefact. Evidence is not an object.", file=sys.stderr)
            return 2
        errors = verify_evidence(args.platform, evidence)
        if errors:
            print("REFUSED: " + "; ".join(errors), file=sys.stderr)
            return 2
        print(f"PASS signed artefact accepted for {args.platform}")
        return 0

    parser.print_help(sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
