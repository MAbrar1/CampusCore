from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import release_gate  # noqa: E402
import uninstall_check  # noqa: E402


class ReleaseGateTest(unittest.TestCase):
    def test_windows_refuses_when_signing_secrets_are_missing(self) -> None:
        missing = release_gate.missing_signing_secrets("windows-msix", {})
        self.assertIn("WINDOWS_CERTIFICATE_PFX_BASE64", missing)
        self.assertIn("WINDOWS_CERTIFICATE_PASSWORD", missing)
        with self.assertRaises(SystemExit) as context:
            release_gate.assert_signed("windows-msix", {})
        self.assertIn("REFUSED: unsigned artefact", str(context.exception))

    def test_macos_refuses_when_signing_or_notarisation_secrets_are_missing(self) -> None:
        env = {
            "MACOS_CERTIFICATE_P12_BASE64": "cGxhY2Vob2xkZXI=",
            "MACOS_CERTIFICATE_PASSWORD": "placeholder",
        }
        missing = release_gate.missing_signing_secrets("macos", env)
        self.assertIn("APPLE_ID", missing)
        self.assertIn("APPLE_TEAM_ID", missing)
        self.assertIn("APPLE_APP_SPECIFIC_PASSWORD", missing)

    def test_complete_secret_set_is_accepted(self) -> None:
        windows = {
            "WINDOWS_CERTIFICATE_PFX_BASE64": "cGxhY2Vob2xkZXI=",
            "WINDOWS_CERTIFICATE_PASSWORD": "placeholder",
        }
        self.assertEqual(release_gate.missing_signing_secrets("windows-msix", windows), [])
        mac = {
            "MACOS_CERTIFICATE_P12_BASE64": "cGxhY2Vob2xkZXI=",
            "MACOS_CERTIFICATE_PASSWORD": "placeholder",
            "MACOS_KEYCHAIN_PASSWORD": "placeholder",
            "APPLE_ID": "ci@example.invalid",
            "APPLE_TEAM_ID": "TEAMID0000",
            "APPLE_APP_SPECIFIC_PASSWORD": "placeholder",
        }
        self.assertEqual(release_gate.missing_signing_secrets("macos", mac), [])

    def test_unsigned_msix_evidence_is_refused(self) -> None:
        errors = release_gate.verify_evidence(
            "windows-msix",
            {"platform": "windows-msix", "artefact": "CampusCore.msix", "signature": "unsigned"},
        )
        self.assertTrue(any("unsigned" in error for error in errors))

    def test_signed_msix_evidence_is_accepted(self) -> None:
        self.assertEqual(
            release_gate.verify_evidence(
                "windows-msix",
                {"platform": "windows-msix", "artefact": "CampusCore.msix", "signature": "valid"},
            ),
            [],
        )

    def test_macos_must_be_signed_notarised_and_stapled(self) -> None:
        base = {
            "platform": "macos",
            "artefact": "CampusCore.dmg",
            "signature": "valid",
        }
        self.assertTrue(release_gate.verify_evidence("macos", base))
        signed = dict(base, notarized=True)
        self.assertTrue(any("stapled" in error for error in release_gate.verify_evidence("macos", signed)))
        complete = dict(signed, stapled=True)
        self.assertEqual(release_gate.verify_evidence("macos", complete), [])


class UninstallCheckTest(unittest.TestCase):
    def test_data_removal_leaves_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            install = root / "app"
            data = root / "data"
            self.assertEqual(
                uninstall_check.verify_clean_uninstall(
                    install_paths=[install], data_path=data, data_choice="removed"
                ),
                [],
            )

    def test_leftover_install_or_data_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            install = root / "app"
            data = root / "data"
            install.mkdir()
            (install / "campuscore").write_text("binary", encoding="utf-8")
            data.mkdir()
            (data / "workspace.db").write_text("data", encoding="utf-8")
            errors = uninstall_check.verify_clean_uninstall(
                install_paths=[install], data_path=data, data_choice="removed"
            )
            self.assertEqual(len(errors), 2)

    def test_keep_choice_requires_data_to_remain(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            install = root / "app"
            data = root / "data"
            errors = uninstall_check.verify_clean_uninstall(
                install_paths=[install], data_path=data, data_choice="keep"
            )
            self.assertTrue(any("data-keep" in error for error in errors))
            data.mkdir()
            (data / "workspace.db").write_text("data", encoding="utf-8")
            self.assertEqual(
                uninstall_check.verify_clean_uninstall(
                    install_paths=[install], data_path=data, data_choice="keep"
                ),
                [],
            )


if __name__ == "__main__":
    unittest.main()
