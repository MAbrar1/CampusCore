#!/usr/bin/env python3
"""Build a per-tenant white-label store listing (AP-08, FAM-25).

The input is the base store-listing pack plus two review records:

- the active tenant brand record using the `TenantBrandVersion` JSON fields
  (`tenantId`, `version`, `nameLatin`, `nameUrdu`, `logoUrl`, `primaryColor`,
  `active`);
- an owner approval record with the same `tenantId`, `ownerApproved: true`,
  an approver, an ISO-8601 approval time and the tenant's own store review
  notes.

The output is a review input only. It does not submit anything to a store and
contains no student or guardian data.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

DEFAULT_ROOT = Path(__file__).resolve().parent
DEFAULT_BASE = DEFAULT_ROOT / "store_listing.json"
SCHEMA_VERSION = 1
PLACEHOLDER_MARKERS = ("{{", "}}", "TODO", "TBD", "Lorem ipsum")
ENGLISH_LETTERS = re.compile(r"[A-Za-z]")
URDU_SCRIPT = re.compile(r"[\u0600-\u06ff]")
SAFE_TENANT_ID = re.compile(r"^[A-Za-z0-9._:-]{1,128}$")
HEX_COLOR = re.compile(r"^#[0-9A-Fa-f]{6}$")
HTTPS_URL = re.compile(r"^https://\S+$")
APPROVED_BY_MAX = 120
REVIEW_NOTES_MAX = 2000


def _text(value: Any) -> str:
    return value.strip() if isinstance(value, str) else ""


def _valid_https_url(value: str) -> bool:
    if not value or not HTTPS_URL.fullmatch(value):
        return False
    try:
        parsed = urlsplit(value)
    except ValueError:
        return False
    return (
        parsed.scheme == "https"
        and bool(parsed.hostname)
        and parsed.username is None
        and parsed.password is None
    )


def _has_placeholder(value: str) -> bool:
    return any(marker in value for marker in PLACEHOLDER_MARKERS)


def _positive_int(value: Any) -> int | None:
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        return None
    return value


def _valid_approval_time(value: Any) -> bool:
    text = _text(value)
    if not text:
        return False
    try:
        parsed = dt.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return False
    return parsed.tzinfo is not None


def _base_sections(
    base: Any, errors: list[str]
) -> tuple[dict[str, Any], dict[str, str], dict[str, int]]:
    if not isinstance(base, dict):
        errors.append("store_listing.json: top level must be an object")
        return {}, {}, {}
    if base.get("schemaVersion") != SCHEMA_VERSION:
        errors.append("store_listing.json: schemaVersion must be 1")
    white_label = base.get("whiteLabel")
    if not isinstance(white_label, dict) or white_label.get("supported") is not True:
        errors.append("store_listing.json: whiteLabel.supported must be true")
    limits_raw = base.get("limits")
    if not isinstance(limits_raw, dict):
        errors.append("store_listing.json: limits must be an object")
        limits_raw = {}
    limits: dict[str, int] = {}
    for field, default in (
        ("title", 30),
        ("shortDescription", 80),
        ("fullDescription", 4000),
    ):
        value = _positive_int(limits_raw.get(field, default))
        if value is None:
            errors.append(f"store_listing.json: limits.{field} must be a positive integer")
            value = default
        limits[field] = value
    listings = base.get("listings")
    if not isinstance(listings, dict):
        errors.append("store_listing.json: listings must be an object")
        listings = {}
    sections: dict[str, str] = {}
    for locale in ("en", "ur"):
        entry = listings.get(locale)
        if not isinstance(entry, dict):
            errors.append(f"store_listing.json: missing locale {locale!r}")
            continue
        for field in ("title", "shortDescription", "fullDescription"):
            value = entry.get(field)
            if not _text(value):
                errors.append(f"store_listing.json: {locale}.{field} is empty")
                continue
            if _has_placeholder(value):
                errors.append(
                    f"store_listing.json: {locale}.{field} contains a placeholder marker"
                )
            sections[f"{locale}.{field}"] = value
    return base, sections, limits


def validate_tenant_inputs(
    base: Any, brand: Any, approval: Any
) -> list[str]:
    """Return reasons a white-label listing cannot be built. Empty means valid."""
    errors: list[str] = []
    _base_sections(base, errors)
    if not isinstance(brand, dict):
        errors.append("brand: top level must be an object")
        brand = {}
    if not isinstance(approval, dict):
        errors.append("approval: top level must be an object")
        approval = {}

    version = brand.get("version")
    if isinstance(version, bool) or not isinstance(version, int) or version < 1:
        errors.append("brand: version must be a positive integer")
    tenant_id = _text(brand.get("tenantId"))
    if not SAFE_TENANT_ID.fullmatch(tenant_id):
        errors.append("brand: tenantId must be 1-128 safe identifier characters")
    if brand.get("active") is not True:
        errors.append("brand: only an active brand version can be published")

    names: dict[str, str] = {}
    for locale, field in (("en", "nameLatin"), ("ur", "nameUrdu")):
        name = _text(brand.get(field))
        names[locale] = name
        if not name:
            errors.append(f"brand: {field} is empty")
            continue
        if _has_placeholder(name):
            errors.append(f"brand: {field} contains a placeholder marker")
        if locale == "en" and not ENGLISH_LETTERS.search(name):
            errors.append("brand: nameLatin has no English letters")
        if locale == "ur" and not URDU_SCRIPT.search(name):
            errors.append("brand: nameUrdu has no Urdu script")
    if names["en"] and names["ur"] and names["en"] == names["ur"]:
        errors.append("brand: nameUrdu must not copy nameLatin")

    logo_url = _text(brand.get("logoUrl"))
    if not _valid_https_url(logo_url):
        errors.append("brand: logoUrl must be a non-empty https URL")
    if _has_placeholder(logo_url):
        errors.append("brand: logoUrl contains a placeholder marker")
    primary_color = _text(brand.get("primaryColor"))
    if not HEX_COLOR.fullmatch(primary_color):
        errors.append("brand: primaryColor must be a #RRGGBB colour")

    if approval.get("schemaVersion") != SCHEMA_VERSION:
        errors.append("approval: schemaVersion must be 1")
    if _text(approval.get("tenantId")) != tenant_id:
        errors.append("approval: tenantId must match the brand tenantId")
    if approval.get("ownerApproved") is not True:
        errors.append("approval: ownerApproved must be true")
    approved_by = _text(approval.get("approvedBy"))
    if not approved_by:
        errors.append("approval: approvedBy is empty")
    elif len(approved_by) > APPROVED_BY_MAX:
        errors.append(f"approval: approvedBy must be at most {APPROVED_BY_MAX} characters")
    if not _valid_approval_time(approval.get("approvedAt")):
        errors.append("approval: approvedAt must be an ISO-8601 time with timezone")
    review_notes = _text(approval.get("reviewNotes"))
    if not review_notes:
        errors.append("approval: reviewNotes is empty")
    elif len(review_notes) > REVIEW_NOTES_MAX:
        errors.append(f"approval: reviewNotes must be at most {REVIEW_NOTES_MAX} characters")
    elif _has_placeholder(review_notes):
        errors.append("approval: reviewNotes contains a placeholder marker")
    return errors


def build_tenant_listing(
    base: Any, brand: Any, approval: Any
) -> dict[str, Any]:
    """Return a bilingual white-label listing for one approved tenant brand."""
    errors = validate_tenant_inputs(base, brand, approval)
    if errors:
        raise ValueError("; ".join(errors))
    assert isinstance(base, dict)
    assert isinstance(brand, dict)
    assert isinstance(approval, dict)
    _base, sections, limits = _base_sections(base, [])
    name_en = _text(brand.get("nameLatin"))
    name_ur = _text(brand.get("nameUrdu"))
    generated: dict[str, dict[str, str]] = {}
    for locale, name in (("en", name_en), ("ur", name_ur)):
        if locale == "en":
            header = f"Official app for {name}."
        else:
            header = f"{name} کے لیے آفیشل ایپ۔"
        listing = {
            "title": name,
            "shortDescription": sections[f"{locale}.shortDescription"],
            "fullDescription": f"{header}\n\n{sections[f'{locale}.fullDescription']}",
        }
        for field, limit in (
            ("title", limits["title"]),
            ("shortDescription", limits["shortDescription"]),
            ("fullDescription", limits["fullDescription"]),
        ):
            if len(listing[field]) > limit:
                errors.append(
                    f"{locale}.{field} is {len(listing[field])} characters; limit is {limit}"
                )
            if _has_placeholder(listing[field]):
                errors.append(f"{locale}.{field} contains a placeholder marker")
        generated[locale] = listing
    if errors:
        raise ValueError("; ".join(errors))
    return {
        "schemaVersion": SCHEMA_VERSION,
        "listingType": "tenant-white-label",
        "app": _text(base.get("app")) or "CampusCore",
        "tenantId": _text(brand.get("tenantId")),
        "brandVersion": brand.get("version"),
        "brandAssets": {
            "logoUrl": _text(brand.get("logoUrl")),
            "primaryColor": _text(brand.get("primaryColor")),
        },
        "ownerApproval": {
            "approvedBy": _text(approval.get("approvedBy")),
            "approvedAt": _text(approval.get("approvedAt")),
            "reviewNotes": _text(approval.get("reviewNotes")),
        },
        "requiredLocales": ["en", "ur"],
        "limits": limits,
        "listings": generated,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--brand", required=True, type=Path, help="active tenant brand JSON")
    parser.add_argument(
        "--approval", required=True, type=Path, help="owner approval and review notes JSON"
    )
    parser.add_argument("--base", type=Path, default=DEFAULT_BASE, help="base store_listing.json")
    parser.add_argument("--output", type=Path, help="write listing JSON here instead of stdout")
    args = parser.parse_args(argv)
    try:
        base = json.loads(args.base.read_text(encoding="utf-8"))
        brand = json.loads(args.brand.read_text(encoding="utf-8"))
        approval = json.loads(args.approval.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        print(f"ERROR: cannot read input JSON: {error}", file=sys.stderr)
        return 2
    try:
        listing = build_tenant_listing(base, brand, approval)
    except ValueError as error:
        for item in str(error).split("; "):
            print(f"ERROR: {item}", file=sys.stderr)
        return 1
    encoded = json.dumps(listing, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        try:
            args.output.write_text(encoded, encoding="utf-8")
        except OSError as error:
            print(f"ERROR: cannot write output: {error}", file=sys.stderr)
            return 2
        print(f"WROTE tenant listing for {listing['tenantId']} to {args.output}")
    else:
        print(encoded, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
