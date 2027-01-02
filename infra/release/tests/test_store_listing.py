from __future__ import annotations

import json
import plistlib
import shutil
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = Path(__file__).resolve().parents[3]
PACK = ROOT / "store_listing"
sys.path.insert(0, str(PACK))

import validate_store_listing as validator  # noqa: E402


class StoreListingValidationTest(unittest.TestCase):
    def setUp(self) -> None:
        self._temp = tempfile.TemporaryDirectory()
        self.pack = Path(self._temp.name) / "store_listing"
        shutil.copytree(PACK, self.pack)

    def tearDown(self) -> None:
        self._temp.cleanup()

    def _edit_json(self, filename: str, change) -> None:
        path = self.pack / filename
        data = json.loads(path.read_text(encoding="utf-8"))
        change(data)
        path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")

    def test_checked_in_pack_is_valid(self) -> None:
        self.assertEqual(validator.validate(PACK), [])
        self.assertEqual(validator.main([str(PACK)]), 0)

    def test_missing_locale_is_refused(self) -> None:
        self._edit_json("store_listing.json", lambda data: data["listings"].pop("ur"))
        errors = validator.validate(self.pack)
        self.assertTrue(any("missing locale 'ur'" in error for error in errors))

    def test_over_limit_and_placeholder_text_are_refused(self) -> None:
        def change(data):
            data["listings"]["en"]["title"] = "CampusCore " + "x" * 40
            data["listings"]["ur"]["shortDescription"] = "TODO translate this"

        self._edit_json("store_listing.json", change)
        errors = validator.validate(self.pack)
        self.assertTrue(any("limit is 30" in error for error in errors))
        self.assertTrue(any("placeholder marker 'TODO'" in error for error in errors))

    def test_version_history_checks_duplicates_urdu_order_and_missing_file(self) -> None:
        def change(data):
            entries = data["entries"]
            entries.append(dict(entries[0]))
            entries[1]["summaryUr"] = entries[1]["summaryEn"]
            entries.append(
                {
                    "version": "8.9.0",
                    "date": "2027-01-03",
                    "status": "released",
                    "summaryEn": "Older release summary.",
                    "summaryUr": "پرانی ریلیز کا خلاصہ۔",
                }
            )

        self._edit_json("version_history.json", change)
        errors = validator.validate(self.pack)
        self.assertTrue(any("repeats version" in error for error in errors))
        self.assertTrue(any("summaryUr must not copy summaryEn" in error for error in errors))
        self.assertTrue(any("newest first" in error for error in errors))

        (self.pack / "version_history.json").unlink()
        missing = validator.validate(self.pack)
        self.assertTrue(
            any("missing required file: version_history.json" in error for error in missing)
        )

    def test_privacy_map_tracking_and_missing_inputs_are_refused(self) -> None:
        def change(data):
            first = data["categories"][0]
            first["usedForTracking"] = True
            del first["appleInputs"]

        self._edit_json("privacy_data_map.json", change)
        errors = validator.validate(self.pack)
        self.assertTrue(any("cross-app tracking" in error for error in errors))
        self.assertTrue(any("missing appleInputs" in error for error in errors))

    def test_privacy_inputs_come_from_collected_data_map_categories(self) -> None:
        data = json.loads((PACK / "privacy_data_map.json").read_text(encoding="utf-8"))
        summary = validator.privacy_label_inputs(data)
        self.assertEqual(
            [item["sourceCategory"] for item in summary["apple"]],
            [item["id"] for item in data["categories"] if item.get("collected")],
        )
        self.assertEqual(
            [item["sourceCategory"] for item in summary["google"]],
            [item["id"] for item in data["categories"] if item.get("collected")],
        )
        for item in summary["apple"]:
            self.assertTrue(item["categories"])
            self.assertTrue(item["purposes"])
            self.assertFalse(item["usedForTracking"])
        for item in summary["google"]:
            self.assertTrue(item["categories"])
            self.assertTrue(item["purposes"])
            self.assertTrue(item["encryptedInTransit"])
            self.assertTrue(item["deletionPath"])

    def test_uncollected_category_is_left_out_of_privacy_inputs(self) -> None:
        data = json.loads((PACK / "privacy_data_map.json").read_text(encoding="utf-8"))
        data["categories"][0]["collected"] = False
        summary = validator.privacy_label_inputs(data)
        self.assertNotIn(
            data["categories"][0]["id"],
            [item["sourceCategory"] for item in summary["apple"]],
        )

    def test_shot_list_refuses_non_synthetic_shot_data(self) -> None:
        self._edit_json(
            "shot_list.json",
            lambda data: data["screenshots"][0].__setitem__("data", "real"),
        )
        errors = validator.validate(self.pack)
        self.assertTrue(
            any("screenshots[0] must use synthetic data only" in error for error in errors)
        )

    def test_shot_list_checks_video_length_and_fixture_id(self) -> None:
        def change(data):
            data["previewVideo"]["shots"][0]["durationSeconds"] = 30
            data["previewVideo"]["shots"][1]["durationSeconds"] = 5
            data["screenshots"][1]["fixtureId"] = "real-school"

        self._edit_json("shot_list.json", change)
        errors = validator.validate(self.pack)
        self.assertTrue(
            any("exceed maxDurationSeconds" in error for error in errors)
        )
        self.assertTrue(
            any("must reference synthetic dataset" in error for error in errors)
        )

    def test_shot_list_markdown_needs_unchecked_item_for_each_shot(self) -> None:
        path = self.pack / "screenshot_shot_list.md"
        text = path.read_text(encoding="utf-8")
        path.write_text(text.replace("- [ ] shot-01-home-en", "- [x] shot-01-home-en"), encoding="utf-8")
        errors = validator.validate(self.pack)
        self.assertTrue(
            any("missing unchecked item for 'shot-01-home-en'" in error for error in errors)
        )

    def test_release_template_requires_all_placeholders(self) -> None:
        path = self.pack / "release_notes_template.md"
        path.write_text(
            path.read_text(encoding="utf-8").replace("{{fixes_ur}}", ""),
            encoding="utf-8",
        )
        errors = validator.validate(self.pack)
        self.assertTrue(any("missing placeholder {{fixes_ur}}" in error for error in errors))

    def test_checklist_requires_apple_and_google_sections(self) -> None:
        path = self.pack / "review_checklist.md"
        text = path.read_text(encoding="utf-8")
        path.write_text(text.replace("## Google Play review", "## Other review"), encoding="utf-8")
        errors = validator.validate(self.pack)
        self.assertTrue(
            any("missing section '## Google Play review'" in error for error in errors)
        )

    def test_cli_refuses_invalid_pack(self) -> None:
        self._edit_json("privacy_data_map.json", lambda data: data["categories"].clear())
        self.assertEqual(validator.main([str(self.pack)]), 1)


class DeepLinkOsRegistrationTest(unittest.TestCase):
    def test_macos_plist_registers_campuscore_scheme(self) -> None:
        plist_path = REPO / "apps/campuscore/macos/Runner/Info.plist"
        with plist_path.open("rb") as handle:
            plist = plistlib.load(handle)
        url_types = plist.get("CFBundleURLTypes", [])
        schemes = [scheme for entry in url_types for scheme in entry.get("CFBundleURLSchemes", [])]
        self.assertIn("campuscore", schemes)

    def test_windows_manifest_registers_campuscore_protocol(self) -> None:
        manifest = REPO / "infra/release/windows/AppxManifest.template.xml"
        tree = ET.parse(manifest)
        namespace = "http://schemas.microsoft.com/appx/manifest/uap/windows10"
        extensions = tree.findall(f".//{{{namespace}}}Extension")
        protocol_names = {
            element.attrib.get("Name")
            for extension in extensions
            if extension.attrib.get("Category") == "windows.protocol"
            for element in extension.findall(f".//{{{namespace}}}Protocol")
        }
        self.assertIn("campuscore", protocol_names)

    def test_macos_runner_has_open_url_handler_and_channel(self) -> None:
        delegate = (
            REPO / "apps/campuscore/macos/Runner/AppDelegate.swift"
        ).read_text(encoding="utf-8")
        self.assertIn("application(_ application: NSApplication, open urls: [URL])", delegate)
        self.assertIn('"app.campuscore/deep_links"', delegate)
        self.assertIn('invokeMethod("open", arguments: link)', delegate)


if __name__ == "__main__":
    unittest.main()
