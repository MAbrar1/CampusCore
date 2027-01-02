#!/usr/bin/env python3
"""Release signing gate (AP-01, FAM-25).

The pipeline refuses to build or publish an unsigned MSIX or an unsigned or
un-notarised macOS artefact. Signing keys are read only from CI secrets in the
environment; no key, certificate or password is stored in the repository.

Usage:
  python3 infra/release/release_gate.py --check-env --platform windows-msix
  python3 infra/release/release_gate.py --check-evidence /tmp/evidence.json --platform macos
  python3 infra/release/release_gate.py --check-cert /tmp/signing-cert.pem
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from datetime import datetime, timedelta, timezone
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
CERTIFICATE_MIN_DAYS = 30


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


def certificate_expiry(cert_path: Path, *, openssl: str = "openssl") -> datetime:
    """Read a PEM certificate's notAfter time as a UTC datetime."""
    try:
        completed = subprocess.run(
            [openssl, "x509", "-enddate", "-noout", "-in", str(cert_path)],
            capture_output=True,
            text=True,
            check=False,
            timeout=15,
        )
    except FileNotFoundError as exc:
        raise ValueError("openssl is not installed") from exc
    except (OSError, subprocess.SubprocessError) as exc:
        raise ValueError("openssl could not read the certificate") from exc
    if completed.returncode != 0:
        raise ValueError("certificate file is not a readable PEM certificate")
    output = completed.stdout.strip()
    prefix = "notAfter="
    if not output.startswith(prefix):
        raise ValueError("certificate end date is missing")
    raw = output[len(prefix) :].strip()
    parsed: datetime | None = None
    for pattern in ("%b %d %H:%M:%S %Y %Z", "%b %d %H:%M:%S %Y"):
        try:
            parsed = datetime.strptime(raw, pattern)
            break
        except ValueError:
            continue
    if parsed is None:
        raise ValueError("certificate end date is not valid")
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc)


def certificate_expiry_errors(
    cert_path: Path,
    *,
    now: datetime | None = None,
    minimum_days: int = CERTIFICATE_MIN_DAYS,
    openssl: str = "openssl",
) -> list[str]:
    """Return reasons the signing certificate must not be used. Empty means OK."""
    if minimum_days < 1:
        raise ValueError("minimum_days must be at least 1")
    try:
        expiry = certificate_expiry(cert_path, openssl=openssl)
    except ValueError as exc:
        return [f"signing certificate could not be checked: {exc}"]
    current = now or datetime.now(timezone.utc)
    if current.tzinfo is None:
        current = current.replace(tzinfo=timezone.utc)
    current = current.astimezone(timezone.utc)
    if expiry <= current:
        return [f"signing certificate expired on {expiry.isoformat()}"]
    if expiry - current < timedelta(days=minimum_days):
        return [
            f"signing certificate expires within {minimum_days} days "
            f"on {expiry.isoformat()}"
        ]
    return []


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=sorted(REQUIRED_SECRETS))
    parser.add_argument("--check-env", action="store_true")
    parser.add_argument("--check-evidence", type=Path)
    parser.add_argument("--check-cert", type=Path)
    parser.add_argument("--cert-min-days", type=int, default=CERTIFICATE_MIN_DAYS)
    args = parser.parse_args(argv)

    if args.check_env:
        if not args.platform:
            parser.error("--platform is required for --check-env")
        try:
            assert_signed(args.platform)
        except SystemExit as exc:
            print(str(exc), file=sys.stderr)
            return 2
        print(f"PASS signing secrets are present for {args.platform}")
        return 0

    if args.check_cert:
        if args.cert_min_days < 1:
            parser.error("--cert-min-days must be at least 1")
        errors = certificate_expiry_errors(
            args.check_cert, minimum_days=args.cert_min_days
        )
        if errors:
            print("REFUSED: " + "; ".join(errors), file=sys.stderr)
            return 2
        try:
            expiry = certificate_expiry(args.check_cert)
        except ValueError as exc:
            print(f"REFUSED: signing certificate could not be checked: {exc}", file=sys.stderr)
            return 2
        print(f"PASS signing certificate expires on {expiry.isoformat()}")
        return 0

    if args.check_evidence:
        if not args.platform:
            parser.error("--platform is required for --check-evidence")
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
