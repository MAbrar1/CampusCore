from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = Path(__file__).resolve().parents[3]
PACK = ROOT / "store_listing"
sys.path.insert(0, str(PACK))

import build_tenant_listing as builder  # noqa: E402

BASE = json.loads((PACK / "store_listing.json").read_text(encoding="utf-8"))


def brand() -> dict:
    return {
        "version": 3,
        "tenantId": "11111111-1111-1111-1111-111111111111",
        "nameLatin": "Demo Public School",
        "nameUrdu": "ڈیمو پبلک اسکول",
        "logoUrl": "https://assets.example.invalid/demo-logo.png",
        "primaryColor": "#0B6B58",
        "active": True,
    }


def approval() -> dict:
    return {
        "schemaVersion": 1,
        "tenantId": "11111111-1111-1111-1111-111111111111",
        "ownerApproved": True,
        "approvedBy": "Demo Owner",
        "approvedAt": "2027-01-01T10:00:00Z",
        "reviewNotes": "Synthetic tenant review notes for the demo listing only.",
    }


class TenantListingTest(unittest.TestCase):
    def test_valid_brand_builds_bilingual_white_label_listing(self) -> None:
        listing = builder.build_tenant_listing(BASE, brand(), approval())
        self.assertEqual(listing["schemaVersion"], 1)
        self.assertEqual(listing["listingType"], "tenant-white-label")
        self.assertEqual(listing["tenantId"], brand()["tenantId"])
        self.assertEqual(listing["brandVersion"], 3)
        self.assertEqual(listing["brandAssets"]["logoUrl"], brand()["logoUrl"])
        self.assertEqual(listing["brandAssets"]["primaryColor"], "#0B6B58")
        self.assertEqual(listing["ownerApproval"]["reviewNotes"], approval()["reviewNotes"])
        self.assertEqual(listing["listings"]["en"]["title"], "Demo Public School")
        self.assertEqual(listing["listings"]["ur"]["title"], "ڈیمو پبلک اسکول")
        self.assertTrue(
            listing["listings"]["en"]["fullDescription"].startswith(
                "Official app for Demo Public School."
            )
        )
        self.assertIn(
            BASE["listings"]["en"]["fullDescription"],
            listing["listings"]["en"]["fullDescription"],
        )
        self.assertTrue(
            listing["listings"]["ur"]["fullDescription"].startswith(
                "ڈیمو پبلک اسکول کے لیے آفیشل ایپ۔"
            )
        )
        self.assertEqual(
            listing["listings"]["en"]["shortDescription"],
            BASE["listings"]["en"]["shortDescription"],
        )
        json.dumps(listing, ensure_ascii=False)

    def test_inactive_or_mismatched_brand_and_approval_are_refused(self) -> None:
        inactive = brand()
        inactive["active"] = False
        errors = builder.validate_tenant_inputs(BASE, inactive, approval())
        self.assertTrue(any("active brand version" in error for error in errors))

        wrong_tenant = approval()
        wrong_tenant["tenantId"] = "22222222-2222-2222-2222-222222222222"
        errors = builder.validate_tenant_inputs(BASE, brand(), wrong_tenant)
        self.assertTrue(any("tenantId must match" in error for error in errors))

        no_owner = approval()
        no_owner["ownerApproved"] = False
        errors = builder.validate_tenant_inputs(BASE, brand(), no_owner)
        self.assertTrue(any("ownerApproved must be true" in error for error in errors))

    def test_brand_assets_and_names_are_validated(self) -> None:
        bad = brand()
        bad["logoUrl"] = "http://assets.example.invalid/logo.png"
        bad["primaryColor"] = "green"
        bad["nameUrdu"] = ""
        errors = builder.validate_tenant_inputs(BASE, bad, approval())
        self.assertTrue(any("logoUrl must be a non-empty https URL" in error for error in errors))
        self.assertTrue(any("primaryColor must be a #RRGGBB colour" in error for error in errors))
        self.assertTrue(any("nameUrdu is empty" in error for error in errors))

        copied = brand()
        copied["nameUrdu"] = copied["nameLatin"]
        errors = builder.validate_tenant_inputs(BASE, copied, approval())
        self.assertTrue(any("nameUrdu must not copy nameLatin" in error for error in errors))

    def test_title_limit_and_placeholders_are_refused(self) -> None:
        long_name = brand()
        long_name["nameLatin"] = "Demo Public School With A Very Long Name"
        with self.assertRaises(ValueError) as context:
            builder.build_tenant_listing(BASE, long_name, approval())
        self.assertIn("en.title is", str(context.exception))
        self.assertIn("limit is 30", str(context.exception))

        placeholder = approval()
        placeholder["reviewNotes"] = "TODO write tenant review notes"
        errors = builder.validate_tenant_inputs(BASE, brand(), placeholder)
        self.assertTrue(any("reviewNotes contains a placeholder marker" in error for error in errors))

    def test_approval_time_needs_a_timezone_and_review_notes(self) -> None:
        no_zone = approval()
        no_zone["approvedAt"] = "2027-01-01T10:00:00"
        errors = builder.validate_tenant_inputs(BASE, brand(), no_zone)
        self.assertTrue(any("approvedAt must be an ISO-8601 time with timezone" in error for error in errors))

        no_notes = approval()
        no_notes["reviewNotes"] = ""
        errors = builder.validate_tenant_inputs(BASE, brand(), no_notes)
        self.assertTrue(any("reviewNotes is empty" in error for error in errors))

    def test_logo_url_host_and_approval_lengths_are_bounded(self) -> None:
        for bad_url in (
            "https://",
            "https://user:pass@assets.example.invalid/logo.png",
            "https://?x",
        ):
            bad = brand()
            bad["logoUrl"] = bad_url
            errors = builder.validate_tenant_inputs(BASE, bad, approval())
            self.assertTrue(
                any("logoUrl must be a non-empty https URL" in error for error in errors),
                bad_url,
            )

        long_approver = approval()
        long_approver["approvedBy"] = "A" * 121
        errors = builder.validate_tenant_inputs(BASE, brand(), long_approver)
        self.assertTrue(
            any("approvedBy must be at most 120 characters" in error for error in errors)
        )

        long_notes = approval()
        long_notes["reviewNotes"] = "Synthetic review notes. " * 100
        errors = builder.validate_tenant_inputs(BASE, brand(), long_notes)
        self.assertTrue(
            any("reviewNotes must be at most 2000 characters" in error for error in errors)
        )

    def test_cli_writes_output_and_refuses_invalid_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            brand_path = root / "brand.json"
            approval_path = root / "approval.json"
            output_path = root / "listing.json"
            brand_path.write_text(json.dumps(brand()), encoding="utf-8")
            approval_path.write_text(json.dumps(approval()), encoding="utf-8")
            result = subprocess.run(
                [
                    sys.executable,
                    str(PACK / "build_tenant_listing.py"),
                    "--brand",
                    str(brand_path),
                    "--approval",
                    str(approval_path),
                    "--output",
                    str(output_path),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(output_path.is_file())
            written = json.loads(output_path.read_text(encoding="utf-8"))
            self.assertEqual(written["listings"]["en"]["title"], "Demo Public School")

            approval_path.write_text(json.dumps({"tenantId": brand()["tenantId"]}), encoding="utf-8")
            result = subprocess.run(
                [
                    sys.executable,
                    str(PACK / "build_tenant_listing.py"),
                    "--brand",
                    str(brand_path),
                    "--approval",
                    str(approval_path),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 1)
            self.assertIn("ERROR: approval: ownerApproved must be true", result.stderr)

            result = subprocess.run(
                [
                    sys.executable,
                    str(PACK / "build_tenant_listing.py"),
                    "--brand",
                    str(root / "missing.json"),
                    "--approval",
                    str(approval_path),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
