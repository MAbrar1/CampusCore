from __future__ import annotations

import datetime as dt
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))

import release_gate  # noqa: E402
import uninstall_check  # noqa: E402

BASH = shutil.which("bash")
OPENSSL = shutil.which("openssl")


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


class CertificateExpiryTest(unittest.TestCase):
    def _make_cert(self, cert: Path, days: int) -> Path:
        key = cert.with_suffix(".key")
        result = subprocess.run(
            [
                OPENSSL or "openssl",
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-keyout",
                str(key),
                "-out",
                str(cert),
                "-days",
                str(days),
                "-subj",
                "/CN=CampusCore Test",
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return cert

    @unittest.skipUnless(OPENSSL, "openssl is required to generate test certificates")
    def test_valid_certificate_passes_and_expiring_certificates_are_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            valid = self._make_cert(root / "valid.pem", 365)
            self.assertEqual(release_gate.certificate_expiry_errors(valid), [])
            soon = self._make_cert(root / "soon.pem", 1)
            errors = release_gate.certificate_expiry_errors(soon, minimum_days=30)
            self.assertTrue(any("expires within 30 days" in error for error in errors))
            expired_now = release_gate.certificate_expiry(soon) + dt.timedelta(days=1)
            expired = release_gate.certificate_expiry_errors(soon, now=expired_now)
            self.assertTrue(any("expired on" in error for error in expired))

    def test_unreadable_or_missing_certificate_and_missing_openssl_are_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad = root / "bad.pem"
            bad.write_text("not a certificate", encoding="utf-8")
            bad_errors = release_gate.certificate_expiry_errors(bad)
            self.assertTrue(any("could not be checked" in error for error in bad_errors))
            missing = release_gate.certificate_expiry_errors(root / "missing.pem")
            self.assertTrue(any("could not be checked" in error for error in missing))
            no_openssl = release_gate.certificate_expiry_errors(
                root / "missing.pem", openssl="campuscore-missing-openssl-binary"
            )
            self.assertTrue(any("openssl is not installed" in error for error in no_openssl))
            with self.assertRaises(ValueError):
                release_gate.certificate_expiry_errors(bad, minimum_days=0)

    @unittest.skipUnless(OPENSSL, "openssl is required to generate test certificates")
    def test_certificate_cli_passes_valid_cert_and_refuses_expiring_cert(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            valid = self._make_cert(root / "valid.pem", 365)
            soon = self._make_cert(root / "soon.pem", 1)
            accepted = subprocess.run(
                [
                    sys.executable,
                    str(ROOT / "release_gate.py"),
                    "--check-cert",
                    str(valid),
                    "--cert-min-days",
                    "30",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(accepted.returncode, 0, accepted.stderr)
            self.assertIn("PASS signing certificate expires on", accepted.stdout)
            refused = subprocess.run(
                [
                    sys.executable,
                    str(ROOT / "release_gate.py"),
                    "--check-cert",
                    str(soon),
                    "--cert-min-days",
                    "30",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(refused.returncode, 2)
            self.assertIn("REFUSED:", refused.stderr)
            self.assertIn("expires within 30 days", refused.stderr)


class ReleaseGateCliTest(unittest.TestCase):
    def test_missing_signing_secrets_cli_refuses_both_platforms(self) -> None:
        for platform_name in ("windows-msix", "macos"):
            with self.subTest(platform=platform_name):
                result = subprocess.run(
                    [
                        sys.executable,
                        str(ROOT / "release_gate.py"),
                        "--check-env",
                        "--platform",
                        platform_name,
                    ],
                    env={},
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(result.returncode, 2)
                self.assertIn("REFUSED: unsigned artefact", result.stderr)

    def test_signed_and_unsigned_evidence_cli(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            signed = root / "signed.json"
            unsigned = root / "unsigned.json"
            signed.write_text(
                json.dumps(
                    {
                        "platform": "windows-msix",
                        "artefact": "CampusCore.msix",
                        "signature": "valid",
                    }
                ),
                encoding="utf-8",
            )
            unsigned.write_text(
                json.dumps(
                    {
                        "platform": "windows-msix",
                        "artefact": "CampusCore.msix",
                        "signature": "unsigned",
                    }
                ),
                encoding="utf-8",
            )
            accepted = subprocess.run(
                [
                    sys.executable,
                    str(ROOT / "release_gate.py"),
                    "--check-evidence",
                    str(signed),
                    "--platform",
                    "windows-msix",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(accepted.returncode, 0, accepted.stderr)
            self.assertIn("PASS signed artefact accepted", accepted.stdout)
            refused = subprocess.run(
                [
                    sys.executable,
                    str(ROOT / "release_gate.py"),
                    "--check-evidence",
                    str(unsigned),
                    "--platform",
                    "windows-msix",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(refused.returncode, 2)
            self.assertIn("REFUSED:", refused.stderr)


class PipelineScriptTest(unittest.TestCase):
    @unittest.skipUnless(BASH, "bash is required to run the release shell scripts")
    def test_macos_build_script_refuses_unsigned_build_without_secrets(self) -> None:
        result = subprocess.run(
            [BASH, str(ROOT / "build_macos.sh")],
            env={},
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("REFUSED: unsigned artefact", result.stderr)

    @unittest.skipUnless(BASH, "bash is required to run the uninstall shell script")
    def test_macos_uninstall_script_removes_install_data_and_preferences(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home = root / "home"
            install = root / "CampusCore.app"
            data = home / "Library" / "Application Support" / "CampusCore"
            cache = home / "Library" / "Caches" / "CampusCore"
            prefs = home / "Library" / "Preferences" / "app.campuscore.desktop.plist"
            backup = root / "backups" / "CampusCore-backup.tar.gz"
            registry = home / "Library" / "Preferences" / "app.campuscore.uninstall.jsonl"
            (install / "Contents").mkdir(parents=True)
            (install / "Contents" / "Info.plist").write_text("app", encoding="utf-8")
            data.mkdir(parents=True)
            (data / "workspace.db").write_text("data", encoding="utf-8")
            (data / "nested").mkdir()
            (data / "nested" / "notes.txt").write_text("notes", encoding="utf-8")
            cache.mkdir(parents=True)
            (cache / "cache.bin").write_text("cache", encoding="utf-8")
            prefs.parent.mkdir(parents=True)
            prefs.write_text("prefs", encoding="utf-8")
            env = {
                "HOME": str(home),
                "CAMPUSCORE_APP_PATH": str(install),
                "CAMPUSCORE_DATA_PATH": str(data),
                "CAMPUSCORE_CACHE_PATH": str(cache),
                "CAMPUSCORE_REGISTRY_LOG": str(registry),
            }
            result = subprocess.run(
                [
                    BASH,
                    str(ROOT / "uninstall_macos.sh"),
                    "--remove-data",
                    "--confirm-remove-data",
                    "REMOVE CAMPUSCORE DATA",
                    "--backup-path",
                    str(backup),
                ],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("local data removed", result.stdout)
            self.assertTrue(backup.is_file())
            with tarfile.open(backup, "r:gz") as archive:
                names = archive.getnames()
                self.assertTrue(any(name.endswith("workspace.db") for name in names))
                self.assertTrue(any(name.endswith("nested/notes.txt") for name in names))
                member = next(name for name in names if name.endswith("workspace.db"))
                extracted = archive.extractfile(member)
                self.assertIsNotNone(extracted)
                if extracted is not None:
                    self.assertEqual(extracted.read(), b"data")
            self.assertFalse(install.exists())
            self.assertFalse(data.exists())
            self.assertFalse(cache.exists())
            self.assertFalse(prefs.exists())
            logged = json.loads(registry.read_text(encoding="utf-8").strip().splitlines()[-1])
            self.assertEqual(logged["choice"], "removed")
            self.assertTrue(logged["backupVerified"])
            self.assertTrue(logged["dataExisted"])
            self.assertEqual(logged["backupPath"], str(backup))
            self.assertEqual(
                uninstall_check.verify_clean_uninstall(
                    install_paths=[install],
                    data_path=data,
                    data_choice="removed",
                    extra_paths=[cache, prefs],
                ),
                [],
            )

    @unittest.skipUnless(BASH, "bash is required to run the uninstall shell script")
    def test_macos_uninstall_script_keeps_data_by_default(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home = root / "home"
            install = root / "CampusCore.app"
            data = home / "Library" / "Application Support" / "CampusCore"
            cache = home / "Library" / "Caches" / "CampusCore"
            install.mkdir(parents=True)
            (install / "CampusCore").write_text("app", encoding="utf-8")
            data.mkdir(parents=True)
            (data / "workspace.db").write_text("data", encoding="utf-8")
            cache.mkdir(parents=True)
            (cache / "cache.bin").write_text("cache", encoding="utf-8")
            registry = home / "Library" / "Preferences" / "app.campuscore.uninstall.jsonl"
            env = {
                "HOME": str(home),
                "CAMPUSCORE_APP_PATH": str(install),
                "CAMPUSCORE_DATA_PATH": str(data),
                "CAMPUSCORE_CACHE_PATH": str(cache),
                "CAMPUSCORE_REGISTRY_LOG": str(registry),
            }
            result = subprocess.run(
                [BASH, str(ROOT / "uninstall_macos.sh")],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Local data was kept", result.stdout)
            self.assertFalse(install.exists())
            self.assertTrue((data / "workspace.db").is_file())
            self.assertTrue((cache / "cache.bin").is_file())
            logged = json.loads(registry.read_text(encoding="utf-8").strip().splitlines()[-1])
            self.assertEqual(logged["choice"], "keep")
            self.assertFalse(logged["backupVerified"])
            self.assertTrue(logged["dataExisted"])
            self.assertEqual(logged["backupPath"], "")
            self.assertEqual(
                uninstall_check.verify_clean_uninstall(
                    install_paths=[install],
                    data_path=data,
                    data_choice="keep",
                ),
                [],
            )

    @unittest.skipUnless(BASH, "bash is required to run the uninstall shell script")
    def test_macos_uninstall_script_refuses_unknown_arguments(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            install = root / "CampusCore.app"
            install.mkdir()
            (install / "CampusCore").write_text("app", encoding="utf-8")
            result = subprocess.run(
                [BASH, str(ROOT / "uninstall_macos.sh"), "--bogus"],
                env={"CAMPUSCORE_APP_PATH": str(install)},
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn("Unknown argument", result.stderr)
            self.assertTrue(install.is_dir())

    @unittest.skipUnless(BASH, "bash is required to run the uninstall shell script")
    def test_macos_uninstall_script_refuses_unsafe_data_removal(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            home = root / "home"
            install = root / "CampusCore.app"
            data = root / "data" / "CampusCore"
            backup = root / "backup.tar.gz"
            registry = root / "registry.jsonl"
            install.mkdir(parents=True)
            (install / "CampusCore").write_text("app", encoding="utf-8")
            data.mkdir(parents=True)
            (data / "workspace.db").write_text("data", encoding="utf-8")
            env = {
                "HOME": str(home),
                "CAMPUSCORE_APP_PATH": str(install),
                "CAMPUSCORE_DATA_PATH": str(data),
                "CAMPUSCORE_CACHE_PATH": str(root / "cache"),
                "CAMPUSCORE_REGISTRY_LOG": str(registry),
            }
            base = [BASH, str(ROOT / "uninstall_macos.sh")]
            refusal_cases = [
                (
                    "missing-confirmation",
                    ["--remove-data", "--backup-path", str(backup)],
                ),
                (
                    "wrong-confirmation",
                    [
                        "--remove-data",
                        "--confirm-remove-data",
                        "remove data",
                        "--backup-path",
                        str(backup),
                    ],
                ),
                (
                    "missing-backup",
                    [
                        "--remove-data",
                        "--confirm-remove-data",
                        "REMOVE CAMPUSCORE DATA",
                    ],
                ),
                (
                    "backup-inside-data",
                    [
                        "--remove-data",
                        "--confirm-remove-data",
                        "REMOVE CAMPUSCORE DATA",
                        "--backup-path",
                        str(data / "backup.tar.gz"),
                    ],
                ),
            ]
            for name, args in refusal_cases:
                with self.subTest(case=name):
                    result = subprocess.run(
                        base + args,
                        env=env,
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                    self.assertIn("REFUSED:", result.stderr)
                    self.assertTrue(install.is_dir())
                    self.assertTrue((data / "workspace.db").is_file())
                    self.assertFalse(backup.exists())
                    self.assertFalse(registry.exists())
            existing_backup = root / "existing.tar.gz"
            existing_backup.write_text("keep", encoding="utf-8")
            result = subprocess.run(
                base
                + [
                    "--remove-data",
                    "--confirm-remove-data",
                    "REMOVE CAMPUSCORE DATA",
                    "--backup-path",
                    str(existing_backup),
                ],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn("already exists", result.stderr)
            self.assertEqual(existing_backup.read_text(encoding="utf-8"), "keep")
            self.assertTrue(install.is_dir())
            self.assertTrue((data / "workspace.db").is_file())

    @unittest.skipUnless(BASH, "bash is required to check shell syntax")
    def test_shell_scripts_parse(self) -> None:
        for name in ("build_macos.sh", "uninstall_macos.sh"):
            result = subprocess.run(
                [BASH, "-n", str(ROOT / name)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, f"{name}: {result.stderr}")

    def test_signing_and_uninstall_scripts_have_required_gates(self) -> None:
        msix = (ROOT / "build_msix.ps1").read_text(encoding="utf-8")
        macos = (ROOT / "build_macos.sh").read_text(encoding="utf-8")
        windows_uninstall = (ROOT / "uninstall_windows.ps1").read_text(encoding="utf-8")
        self.assertIn("--check-cert", msix)
        self.assertIn("--check-cert", macos)
        for token in (
            "REMOVE CAMPUSCORE DATA",
            "ConfirmRemoveData",
            "BackupPath",
            "Compress-Archive",
            "RegistryPath",
            "DataChoice",
            "BackupVerified",
        ):
            self.assertIn(token, windows_uninstall)

    def test_release_workflow_uninstall_uses_confirmation_and_backup(self) -> None:
        workflow = (REPO / ".github/workflows/release.yml").read_text(encoding="utf-8")
        self.assertIn('--confirm-remove-data "REMOVE CAMPUSCORE DATA"', workflow)
        self.assertIn('--backup-path "$BACKUP_PATH"', workflow)
        self.assertIn("-ConfirmRemoveData 'REMOVE CAMPUSCORE DATA'", workflow)
        self.assertIn("-BackupPath $backupPath", workflow)
        self.assertIn("ci-uninstall-marker.txt", workflow)
        self.assertIn("HKCU:\\Software\\CampusCore\\Uninstall", workflow)
        self.assertIn('"backupVerified":true', workflow)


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
