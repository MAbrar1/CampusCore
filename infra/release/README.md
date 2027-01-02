# Release pipeline and checks (FAM-25, AP-01, AP-02, AP-09)

The release pipeline builds signed desktop artefacts and refuses to publish an
unsigned or un-notarised build. Signing keys are **CI secrets only**; no
certificate, private key or password is stored in this repository.

## Artefacts

| Platform | Artefact | Signing and verification |
|---|---|---|
| Windows | Signed MSIX (`dist/CampusCore.msix`) | Certificate PFX imported from `WINDOWS_CERTIFICATE_PFX_BASE64`; signed with `signtool`; `Get-AuthenticodeSignature` must report `Valid` |
| macOS | Signed and notarised DMG and ZIP (`apps/campuscore/macos` runner project) | Developer ID Application certificate imported into a temporary keychain; hardened runtime `codesign`; `notarytool submit --wait`; `stapler staple` and `validate`; `spctl` assessment; the DMG is signed, notarised and stapled too |

## CI secrets

Set these in GitHub → Settings → Secrets and variables → Actions. Values are
never printed or written into the repository.

| Secret | Used by | Purpose |
|---|---|---|
| `WINDOWS_CERTIFICATE_PFX_BASE64` | Windows MSIX job | Base64 of the code-signing PFX |
| `WINDOWS_CERTIFICATE_PASSWORD` | Windows MSIX job | PFX password |
| `MACOS_CERTIFICATE_P12_BASE64` | macOS job | Base64 of the Developer ID Application P12 |
| `MACOS_CERTIFICATE_PASSWORD` | macOS job | P12 password |
| `MACOS_KEYCHAIN_PASSWORD` | macOS job | Temporary CI keychain password |
| `APPLE_ID` | macOS job | Apple ID for notarisation |
| `APPLE_TEAM_ID` | macOS job | Apple team id |
| `APPLE_APP_SPECIFIC_PASSWORD` | macOS job | App-specific password for notarisation |

Optional environment values: `RELEASE_VERSION` (defaults to `9.0.0`).

## Pipeline gates

1. `release_gate.py --check-env` refuses the job before a build starts when any
   required CI secret is missing. Exit code 2 means **REFUSED: unsigned artefact**.
2. Signing certificate expiry gate: both build scripts extract the signing
   certificate and run `release_gate.py --check-cert`. The gate refuses an
   expired certificate or one that expires within 30 days, before the app is
   built or signed. Exit code 2 means **REFUSED**; a readable certificate
   reports its expiry date in the message.
3. Windows `build_msix.ps1` signs the MSIX and writes signature evidence. The
   job runs `release_gate.py --check-evidence`.
4. macOS `build_macos.sh` checks that `apps/campuscore/macos/Runner.xcodeproj`
   exists, then signs with hardened runtime, notarises, staples and validates
   the app and DMG. The job runs `release_gate.py --check-evidence`, which
   rejects an unsigned, un-notarised or unstapled artefact.
5. Clean uninstall check: the job installs the artefact, writes a marker file
   in the data folder, runs the uninstall script with data removal, the typed
   confirmation phrase and a backup path in the runner temp folder, checks the
   backup archive contains the marker and the choice log records removal with a
   verified backup, then runs `uninstall_check.py` to prove the install, data,
   cache and preference paths are gone. The data-keep choice keeps the data path.

## Certificate expiry check (AP-01)

`release_gate.py --check-cert PATH` reads the certificate end date with
`openssl x509 -enddate -noout -in PATH`. It prints the expiry date and exits 0
when at least 30 days remain (adjust with `--cert-min-days N`). It prints
`REFUSED: ...` and exits 2 when the certificate is expired, expires within the
warning window, cannot be read, or `openssl` is missing. Tests generate
self-signed certificates with `openssl` in a temporary folder and check valid,
soon-to-expire, expired, malformed, missing-file and missing-`openssl` cases.
This is a release-time alert: a certificate near expiry stops the signed build
before an artefact is produced. No real signing certificate was available in
this VM, so the certificate gate has not run against the real CI certificate.

## Safe uninstall choices (AP-02)

Local data is kept by default on both platforms. Data removal needs all of
these:

- the typed confirmation phrase `REMOVE CAMPUSCORE DATA`:
  `--confirm-remove-data "REMOVE CAMPUSCORE DATA"` on macOS and
  `-ConfirmRemoveData 'REMOVE CAMPUSCORE DATA'` on Windows;
- a new backup archive path outside the data folder (`--backup-path` on macOS,
  `-BackupPath` on Windows); the script refuses an existing backup path, creates
  a `.tar.gz` archive on macOS or a `.zip` archive on Windows, then verifies the
  archive can be opened and its file list matches the data files. If backup or
  verification fails, the app and data stay in place;
- a successful uninstall logs the choice, backup path, backup verification flag,
  whether data existed and the UTC time. Windows writes
  `HKCU:\Software\CampusCore\Uninstall`; macOS appends JSON lines to
  `~/Library/Preferences/app.campuscore.uninstall.jsonl` (or
  `CAMPUSCORE_REGISTRY_LOG`) and writes `app.campuscore.uninstall` defaults when
  `defaults` is available.

If no data folder exists, removal does not need a backup and logs
`backupVerified: false` with `dataExisted: false`. The macOS script is tested on
Linux with temporary paths, a real archive extraction check and refusal cases.
The Windows script has static checks only here; real Windows/macOS uninstall
runs and real clean-VM checks stay open.

## Dry run and tests

```bash
python3 -m unittest discover -s infra/release/tests -v
python3 infra/release/release_gate.py --check-env --platform windows-msix  # fails without secrets
python3 infra/release/release_gate.py --check-env --platform macos  # fails without secrets
```

`tests/test_release_gate.py` is the pipeline dry run. It proves unsigned
evidence and missing secrets are refused through both the helpers and the CLI,
signed MSIX is accepted, macOS needs signed + notarised + stapled evidence,
certificate expiry checks pass valid certificates and refuse near-expiry,
expired, malformed or unreadable certificates, the macOS build script refuses
to run without signing secrets and checks certificate expiry, and the macOS
uninstall script needs the typed phrase and verified backup before removing
app, data, cache and preferences, keeps data by default, refuses unsafe removal
and unknown arguments, and logs the choice. The uninstall script test uses
temporary paths on Linux; it is not a real macOS install. The Windows
uninstall and signing scripts have static checks here because PowerShell is not
available in this VM. Clean uninstall checks cover both data choices. Real
install/uninstall runs on clean GitHub Windows and macOS runners in
`.github/workflows/release.yml` and require the secrets above. The normal CI
job `release-gate` runs the dry run and refusal checks on every push.

## Performance report checker (AP-09)

`perf_budget_check.py` checks one performance report JSON against the
provisional budgets for `android_2gb` or `school_pc`. See
`docs/engineering/PERF_BUDGET.md`.

```bash
python3 infra/release/perf_budget_check.py path/to/report.json
python3 infra/release/test_perf_budget_check.py
```

The checker exits `0` when every metric passes, `1` for a missing, unknown,
invalid or over-budget metric, and `2` when the file cannot be read or is not
valid JSON. It reads one local file only. The budgets are **ASSUMED** provisional
limits; `AP-09` stays `in_progress` until target-hardware runs are measured.

## Store listing readiness pack (AP-08)

`store_listing/` holds English and Urdu listing text, privacy-label inputs
derived from `privacy_data_map.json`, a checked synthetic-only screenshot and
preview-video shot list (`shot_list.json` and `screenshot_shot_list.md`), a
bilingual release-note template, an Apple/Google review checklist and a
per-tenant white-label listing builder. Validate it with:

```bash
python3 infra/release/store_listing/validate_store_listing.py infra/release/store_listing
python3 infra/release/store_listing/validate_store_listing.py --privacy-summary infra/release/store_listing
```

The normal CI `release-gate` job runs the validator and
`tests/test_store_listing.py`. The validator checks synthetic-only shot data,
shot-list coverage in the markdown and the 30-second video limit. The pack is a
readiness input only: real screenshots, preview video, store-console entry, live
policy/support URLs and real Apple and Google review results are still open, so
`AP-08` stays `todo`.

`build_tenant_listing.py` builds a per-tenant white-label EN/UR listing from an
active `TenantBrandVersion` brand record and an owner approval record. It
checks tenant ID match, owner approval, review notes, brand name and assets,
base text limits and placeholder markers; `tests/test_tenant_listing.py` runs
in the same release-gate dry run. The output is a review input only.

## Open qualification items

* Real clean-VM install/uninstall for every supported OS release (the pipeline
  covers clean GitHub runners).
* Real certificate signing and Apple notarisation have not run yet; they need
  the CI secrets and clean Windows/macOS runners. `AP-01` and `AP-02` stay
  `in_progress` until those runs pass.
* The certificate expiry gate has not run against the real CI signing
  certificates; renewal and key-custody approval (PRODUCT_SPEC §15) remain
  process items.
* The Windows uninstall script's typed confirmation, backup verification and
  registry log are static-checked here only; a real Windows uninstall run is
  still needed.
* macOS Developer ID and Apple notarisation account are release-time secrets;
  the local workstation cannot notarise.
