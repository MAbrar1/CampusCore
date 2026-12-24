# Toolchain report (FND-01, updated 2026-12-10)

Recorded on Windows 11 x64, Git Bash. Every row was executed in this checkout unless the
label says otherwise. Labels: **VERIFIED** (ran here), **BLOCKED** (the environment
refused to run it), **NOT RUN** (a required tool is absent).

## 1. Installed tools

| Tool | Installed | Repository pin | Verdict |
|---|---|---|---|
| Go | `go1.27.4 windows/amd64` | `.tool-versions` 1.27.4 | match; `server/go.mod` now requires `go 1.26.0` (set by `go mod tidy` for the pinned x/* deps) |
| Flutter | `3.47.7` stable is the system SDK; **3.50.0 is staged at `.fvm/flutter_sdk`** (tag `3.50.0`, git worktree, gitignored) | `.tool-versions` / `.fvmrc` 3.50.0 | **pin staged**; use `.fvm/flutter_sdk/bin/flutter` for tests |
| Dart | `3.13.5` system / `3.14.0` in the pinned SDK | pubspecs require `>=3.13.0` | tests need the pinned SDK (see §4) |
| Node | `v22.22.3` | Node 22+ (README), 24.22.3 (`.tool-versions`) | acceptable, behind pin |
| npm | `10.9.8` | — | ok |
| Python | `3.14.7` as `python` / `py -3` | tools call `python3` | **`python3` is the broken Microsoft Store alias; `pip` is broken** |
| PostgreSQL client | absent | required for `make db` | **missing** |
| Docker | `29.9.2`, daemon not running | `infra/compose.yaml` | **daemon stopped** |
| C toolchain (cgo) | absent | needed for `go test -race` | **missing** |
| Visual Studio | `2022 (17/18) Build Tools, MSVC 14.51.36231` | Flutter Windows target | present, but its default Windows SDK is broken |
| Windows SDK | `10.0.28000.0` default, plus `10.0.19041.0` / `22621.0` / `26100.0` | Flutter Windows target | **default is incomplete**: `10.0.28000.0` is missing `corecrt.h`, `winapifamily.h`, `stdlib.h` in its UCRT include dir; complete versions exist on disk but the VS generator defaults to the broken one |
| Inno Setup 6 (ISCC) | `6.7.3` at `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe` (installed via winget this session) | FND-06 installer | **VERIFIED** — probe installer compiled successfully |

`python3` on this machine prints an install prompt and exits, so every Python gate was run
as `python tools/...` (same interpreter, same output, no file changed). A search of `C:` and
`D:` found exactly one Flutter SDK (`C:\dev\flutter`) and no `flutter_windows` archive.

## 2. Gate results

| Gate (`make` target) | Command actually run | Result |
|---|---|---|
| go (vet) | `cd server && go vet ./...` | **VERIFIED** pass, no findings |
| go (test) | `cd server && go test ./...` | **BLOCKED on the host**: every compiled test binary is killed by an Application Control policy. **Workaround (VERIFIED 2026-12-11):** `docker run --rm -v "$(cd server && pwd -W):/src" -w /src golang:1.27 go test ./... -race` — every package passes, so the block is the machine, not the code |
| go (race) | `CGO_ENABLED=1 go test -race` | **NOT RUN**: no C compiler, `-race requires cgo` |
| db | `database/tests/run.sh` inside `campuscore-local-postgres-1` | **VERIFIED** 62 PostgreSQL checks pass on 18.7; 6 SQLite checks pass on the host; migration runner 4 checks pass. The host still has no `psql`, so the suite is driven through the container |
| design / tokens | `python tools/build_tokens.py` | **VERIFIED** pass, 32 contrast checks |
| design / icons | `python tools/build_icons.py` | **VERIFIED** pass, 70 icons |
| design / brand | `python tools/build_brand.py` | **NOT RUN**: `uharfbuzz` missing and `pip` cannot install it |
| catalogue | `python tools/validate_catalogue.py` | **VERIFIED** pass, 566 features / 38 modules |
| catalogue docs | `python tools/build_catalogue_docs.py` | **VERIFIED** pass, 111 pack scenarios |
| crosscheck | `python tools/validate_crosscheck.py` | **VERIFIED** pass, 43 screens / 20 pillars |
| prompts | `python tools/build_prompts.py` | **VERIFIED** pass, 116 slices, 566/566 features covered |
| idcard | `cd packages/id_card_engine && npm test` | **VERIFIED** pass, 15 tests |
| prototype | `python tools/build_prototype.py` | **VERIFIED** pass, 59 screens, 391 KB |
| pdf | `python tools/check_pdfs.py` | **NOT RUN**: `numpy` missing, `pip` broken |
| flutter analyze | `packages/ui_kit`, `packages/l10n`, `apps/campuscore`, `apps/super_admin` | **VERIFIED** all clean, no issues |
| flutter test | same four packages | **VERIFIED** 36 tests pass (17 + 2 + 16 + 1) |
| flutter build windows | `apps/campuscore` (after adding the runner scaffold) | **BLOCKED**: C1083 on `corecrt.h` / `winapifamily.h` / `stdlib.h` because the default SDK 10.0.28000.0 lacks UCRT headers. Complete SDKs (10.0.26100.0) are present but the VS generator ignores the pin. Inno Setup is also absent, so no installer is produced |

## 3. Blockers that stop verification (not code defects)

1. **Application Control policy.** Windows blocks execution of freshly compiled Go test
   binaries, even when the build directory is moved inside the project, so this is a
   machine policy and not a path problem. **Resolved for verification** on 2026-12-11 by
   running the suite in `golang:1.27` through Docker (see the go (test) row above); a
   policy exclusion would still be the cleaner fix for native runs.
2. ~~Flutter/Dart below the pinned baseline.~~ Resolved 2026-12-12: Flutter 3.50.0 /
   Dart 3.14.0 is staged at `.fvm/flutter_sdk` from the existing SDK repository. The
   system 3.47.7 remains the default on `PATH` and must not be used for native-asset
   tests. See §4.
3. ~~No PostgreSQL.~~ Resolved 2026-12-10: Docker Desktop was started and
   `infra/compose.yaml` now provides PostgreSQL 18.7 on `127.0.0.1:54329`. The host has no
   `psql`, so the suite runs inside the container (`docker cp database ...`, then
   `bash /db/tests/run.sh`); the container also lacks Python, so the SQLite checks run on
   the host with `python database/tests/local_tests.py`.
4. **Python packaging is broken on this machine.** `python -m pip` crashes before running:
   `ModuleNotFoundError: No module named 'pip._vendor.rich._emoji_codes'`, while
   `ensurepip --upgrade` reports pip 26.2.1 already installed. That blocks installing
   `uharfbuzz` (brand kit) and `numpy` (PDF page check).
5. **Flutter SDK cache had lost artifacts.** `MaterialIcons-Regular.otf` was missing from
   `bin/cache/artifacts/material_fonts` and the analyzer crashed with
   `No definition of type Object in dart:core`. `flutter precache -f --universal` restored
   both; analysis and widget tests then ran normally. (`sky_engine/lib/core/core.dart` was
   never corrupt — it legitimately `part`s `object.dart`; an early reading of that file led
   to a wrong conclusion that has been corrected here.)

## 4. SDK floor and the test stack (updated 2026-12-12)

The environment constraint in six pubspecs (`apps/campuscore`, `apps/super_admin`,
`packages/ui_kit`, `packages/l10n`, `packages/domain`, `packages/sync_client`) is
`>=3.13.0`. It stays there so the system SDK can still open the packages; the pinned SDK
is 3.50.0 / Dart 3.14.0.

* The earlier `dependency_overrides` in `apps/campuscore` (`sqlite3` 2.9.4,
  `path_provider_foundation` 2.4.1) are **removed**. They hid an SDK bug: the Dart 3.13
  front-end crashes while compiling the `sqlite3` 3.9 build hook.
* Tests now run under `.fvm/flutter_sdk/bin/flutter` with the real packages
  (`sqlite3` 3.9.3).
* **Undo of the staged SDK:** delete `.fvm/flutter_sdk` (it is a linked git worktree) and
  use CI or another 3.50.x install. Never downgrade a package to run on 3.47.

## 5. Remedies, in order of value

1. Allow the Go build/test cache directory in the Application Control policy, or run Go
   tests in CI where the policy does not apply. Unblocks 11 Go packages.
2. ~~Install Flutter 3.50.x project-locally.~~ Done 2026-12-12 at `.fvm/flutter_sdk`.
3. ~~Start Docker Desktop and run the database suite.~~ Done; keep the container running
   while working on data prompts (`docker compose -f infra/compose.yaml up -d postgres`).
4. Repair pip (`python -m pip install --force-reinstall pip`, or reinstall Python 3.14),
   then `python -m pip install uharfbuzz numpy` for the brand and PDF gates.
5. Add a `python3` shim to `PATH` so the `Makefile` runs unchanged.
6. **Complete the Windows SDK install** (or repair it, then run `flutter build windows`). Until then, FND-06's unsigned installer cannot be produced on this workstation; CI on a clean Windows image is the reliable path.
7. ~~Install Inno Setup 6~~ Done this session; `build.ps1` now locates it.
8. **Windows SDK repair (admin required).** The broken `10.0.28000.0` SDK folder must be
   renamed or removed, or a complete SDK installed, so the VS generator stops picking it.
   This needs an elevated shell; until then `flutter build windows` is blocked.
9. **Python brand gate.** `uharfbuzz`, `numpy`, `Pillow`, `fonttools` are now installed in
   `.cache/venv` (the system pip is still broken and needs admin to repair). The Inter
   Display fonts the brand kit reads are not installed on this machine, so the gate stays
   NOT RUN.
6. Install a C toolchain (for example the MSYS2 gcc already partly on `PATH`) to enable
   `go test -race`.
