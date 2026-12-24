# Bundled font licences (BRD-03)

Both families ship under the SIL Open Font License 1.1 (OFL-1.1). The licence
text is stored next to each font file. The fonts were taken from the Google
Fonts repository (`github.com/google/fonts`, `ofl/` folders), subset with
`fontTools.subset` and instanced to static weights with
`fontTools.varLib.instancer`. Names and copyright notices are unchanged and the
reserved font names are not used for modified versions.

## Inter

- Source: `https://github.com/google/fonts/tree/main/ofl/inter` (`Inter[opsz,wght].ttf`)
- Licence: SIL OFL 1.1 — `packages/ui_kit/lib/fonts/Inter/OFL.txt`
- Copyright: 2020 The Inter Project Authors
- Instances: `opsz=14`, `wght` 400, 600, 700
- Subset ranges: Basic Latin `U+0020–007E`, Latin-1 `U+00A0–00FF`,
  Latin Extended-A `U+0100–017F`, general punctuation `U+2000–206F`,
  currency `U+20A0–20CF` (includes `₨`), minus sign `U+2212`
- Layout features: all kept
- Registered families in both app pubspecs: `Inter` (text) and `Inter Display`
  (display token). Both point at the same files.

| File | Bytes | Size |
|---|---:|---:|
| `packages/ui_kit/lib/fonts/Inter/Inter-Regular.ttf` | 107,768 | 105 KB |
| `packages/ui_kit/lib/fonts/Inter/Inter-SemiBold.ttf` | 107,968 | 105 KB |
| `packages/ui_kit/lib/fonts/Inter/Inter-Bold.ttf` | 108,084 | 106 KB |
| `packages/ui_kit/lib/fonts/Inter/OFL.txt` | 4,377 | 4 KB |

Original variable font: 876,576 bytes (856 KB). Subset total (three weights): **316 KB**.

## Noto Nastaliq Urdu

- Source: `https://github.com/google/fonts/tree/main/ofl/notonastaliqurdu` (`NotoNastaliqUrdu[wght].ttf`)
- Licence: SIL OFL 1.1 — `packages/ui_kit/lib/fonts/NotoNastaliqUrdu/OFL.txt`
- Copyright: 2022 The Noto Project Authors
- Instances: `wght` 400, 700
- Subset ranges: Basic Latin `U+0020–007E`, Latin-1 `U+00A0–00FF`,
  Arabic `U+0600–06FF`, Arabic Supplement `U+0750–077F`,
  Arabic Presentation Forms-A `U+FB50–FDFF`, Forms-B `U+FE70–FEFF`,
  zero-width and bidi marks `U+200C–200F`, general punctuation `U+2000–206F`
- Layout features: all kept (Nastaliq shaping needs the full GSUB/GPOS tables)
- Registered family in both app pubspecs: `Noto Nastaliq Urdu`
- Fallbacks remain `Noto Naskh Arabic`, `Noto Sans Arabic` from the type tokens.

| File | Bytes | Size |
|---|---:|---:|
| `packages/ui_kit/lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Regular.ttf` | 919,716 | 898 KB |
| `packages/ui_kit/lib/fonts/NotoNastaliqUrdu/NotoNastaliqUrdu-Bold.ttf` | 920,440 | 899 KB |
| `packages/ui_kit/lib/fonts/NotoNastaliqUrdu/OFL.txt` | 4,384 | 4 KB |

Original variable font: 690,304 bytes (674 KB). Subset total (two weights): **1,797 KB**.

## Registration and verification

- The font files live in `packages/ui_kit/lib/fonts` because Flutter only lets a
  consumer app reference package fonts through the package's `lib` folder.
- There is one registration path: `apps/campuscore/pubspec.yaml` and
  `apps/super_admin/pubspec.yaml` declare the files with unprefixed family names
  (`Inter`, `Inter Display`, `Noto Nastaliq Urdu`) and weights 400, 600, 700 for
  Inter (and Inter Display) and 400, 700 for Noto Nastaliq Urdu.
- `packages/ui_kit/pubspec.yaml` has no `fonts:` block. Flutter prefixes fonts
  declared in a dependency package with `packages/<package>/`, so declaring them
  there as well would add unused entries and copy the 2.1 MB a second time. The
  package's own golden tests load the files with `FontLoader` instead.
- `apps/campuscore/pubspec.yaml` is the path used by the app and its tests. The
  files are bundled once (2.1 MB total).
- `packages/ui_kit/test/typography/urdu_golden_test.dart` loads the real files
  with `FontLoader` and compares a fixed Urdu sample against
  `test/typography/goldens/urdu_sample.png`. The golden was viewed and shows
  joined Nastaliq glyphs, not boxes.
- Total bundled font size: **2,113 KB** (about 2.1 MB), bundled once.
- `apps/campuscore/test/support/test_fonts.dart` loads the same files with
  `FontLoader`; `test/print/receipt_print_test.dart` uses it and pumps receipts
  with `CampusCoreTheme` in English and Urdu. The A4, A5 and thermal goldens
  were regenerated and viewed: they show real Inter and Nastaliq glyphs.

## Verification

- VERIFIED (unit and golden level in WSL, Flutter 3.50.0): `flutter test` in
  `packages/ui_kit` passes; the Urdu golden and the file/token checks pass.
- VERIFIED (asset manifest): the `apps/campuscore` test build lists unprefixed
  `Inter`, `Inter Display` and `Noto Nastaliq Urdu` families pointing at the
  bundled files.
- Not run: no desktop window was opened or visually reviewed.

## Known limits

- JetBrains Mono (the `mono` token) is not bundled; the token still lists the
  platform fallbacks.
- The Urdu subset keeps all shaping tables, so it is much larger than the Latin
  subset. A smaller file would need dropping contextual alternates, which breaks
  Nastaliq joining. Do not do that.
