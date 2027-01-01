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
2. Windows `build_msix.ps1` signs the MSIX and writes signature evidence. The
   job runs `release_gate.py --check-evidence`.
3. macOS `build_macos.sh` checks that `apps/campuscore/macos/Runner.xcodeproj`
   exists, then signs with hardened runtime, notarises, staples and validates
   the app and DMG. The job runs `release_gate.py --check-evidence`, which
   rejects an unsigned, un-notarised or unstapled artefact.
4. Clean uninstall check: the job installs the artefact, runs the uninstall
   script with data removal, and runs `uninstall_check.py` to prove the install
   and data paths are gone. The data-keep choice keeps the data path.

## Dry run and tests

```bash
python3 -m unittest discover -s infra/release/tests -v
python3 infra/release/release_gate.py --check-env --platform windows-msix  # fails without secrets
python3 infra/release/release_gate.py --check-env --platform macos  # fails without secrets
```

`tests/test_release_gate.py` is the pipeline dry run. It proves unsigned
evidence and missing secrets are refused through both the helpers and the CLI,
signed MSIX is accepted, macOS needs signed + notarised + stapled evidence,
the macOS build script refuses to run without signing secrets, and the macOS
uninstall script removes app, data, cache and preferences with `--remove-data`
while keeping data by default and refusing unknown arguments. The uninstall
script test uses temporary paths on Linux; it is not a real macOS install.
Clean uninstall checks cover both data choices. Real install/uninstall runs on
clean GitHub Windows and macOS runners in `.github/workflows/release.yml` and
requires the secrets above. The normal CI job `release-gate` runs the dry run
and refusal checks on every push.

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
* Certificate renewal and key-custody approval (PRODUCT_SPEC §15).
* macOS Developer ID and Apple notarisation account are release-time secrets;
  the local workstation cannot notarise.
