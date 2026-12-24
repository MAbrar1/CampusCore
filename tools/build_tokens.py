#!/usr/bin/env python3
"""Compile design/tokens.json into design/tokens.css, packages/ui_kit/lib/src/tokens.g.dart,
and docs/design/TOKENS_CONTRAST.md while enforcing WCAG 2.2 AA contrast thresholds.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

CONTRAST_PAIRS: tuple[tuple[str, str, float], ...] = (
    ("text.primary", "bg.surface", 4.5),
    ("text.primary", "bg.canvas", 4.5),
    ("text.secondary", "bg.surface", 4.5),
    ("text.muted", "bg.surface", 4.5),
    ("text.brand", "bg.surface", 4.5),
    ("text.link", "bg.surface", 4.5),
    ("text.accent", "bg.surface", 4.5),
    ("text.inverse", "bg.brand", 4.5),
    ("status.success", "status.success-bg", 4.5),
    ("status.warning", "status.warning-bg", 4.5),
    ("status.danger", "status.danger-bg", 4.5),
    ("status.info", "status.info-bg", 4.5),
    ("status.restricted", "status.restricted-bg", 4.5),
    ("text.brand", "bg.brand-subtle", 4.5),
    ("border.focus", "bg.surface", 3.0),
    ("border.strong", "bg.surface", 3.0),
)

HEX_COLOR_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
NON_IDENT_RE = re.compile(r"[^A-Za-z0-9]+")


class TokenBuildError(ValueError):
    """Raised when design/tokens.json is malformed or violates required invariants."""


@dataclass(frozen=True)
class ContrastRow:
    mode: str
    fg_token: str
    bg_token: str
    fg_hex: str
    bg_hex: str
    ratio: float
    required: float
    passed: bool


def _require_mapping(obj: Any, path: str) -> dict[str, Any]:
    if not isinstance(obj, dict):
        raise TokenBuildError(f"Expected object at '{path}', got {type(obj).__name__}")
    return obj


def _require_list(obj: Any, path: str) -> list[Any]:
    if not isinstance(obj, list):
        raise TokenBuildError(f"Expected list at '{path}', got {type(obj).__name__}")
    return obj


def _normalize_hex(raw: Any, context: str) -> str:
    if not isinstance(raw, str):
        raise TokenBuildError(f"Expected hex string for {context}, got {type(raw).__name__}")
    cleaned = raw.strip()
    if not HEX_COLOR_RE.match(cleaned):
        raise TokenBuildError(f"Invalid hex color '{raw}' for {context}; expected #RRGGBB")
    return f"#{cleaned[1:].upper()}"


def _css_escape_single(value: Any, context: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise TokenBuildError(f"Expected non-empty string for {context}")
    return value.strip().replace("\\", "\\\\").replace("'", "\\'")


def _dart_ident(raw: str, *, allow_leading_digit: bool = False) -> str:
    parts = [p for p in NON_IDENT_RE.split(raw.strip()) if p]
    if not parts:
        raise TokenBuildError(f"Cannot derive Dart identifier from '{raw}'")
    # Keep an existing camelCase tail: only the first character is lowercased, so
    # `sidebarCollapsed` stays `sidebarCollapsed` and `bg.canvas` becomes `bgCanvas`.
    head = parts[0]
    head = head[:1].lower() + head[1:]
    if not allow_leading_digit and head[0].isdigit():
        head = f"t_{head}"
    tail = "".join(p[:1].upper() + p[1:] for p in parts[1:])
    return f"{head}{tail}"


def _dart_color(hex_color: str) -> str:
    normalized = _normalize_hex(hex_color, "Dart color")
    return f"Color(0xFF{normalized[1:]})"


def _type_entry(name: str, entry: Any, tokens: dict[str, Any]) -> tuple[float, float, int, float]:
    """Validates one [size, lineHeight, weight, tracking] scale row."""
    del tokens
    values = _require_list(entry, f"type.scale.{name}")
    if len(values) != 4:
        raise TokenBuildError(f"type.scale.{name} must have four numbers")
    if not all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in values):
        raise TokenBuildError(f"type.scale.{name} entries must be numbers")
    size, line, weight, tracking = values
    if size <= 0 or line <= 0:
        raise TokenBuildError(f"type.scale.{name} size and line height must be positive")
    if weight < 100 or weight > 900:
        raise TokenBuildError(f"type.scale.{name} weight must be between 100 and 900")
    return float(size), float(line), _font_weight(weight), float(tracking)


def _font_weight(weight: float) -> int:
    """Maps a numeric weight to the nearest Flutter FontWeight step."""
    return max(100, min(900, int((weight + 50) // 100 * 100)))


def resolve_palette_hex(tokens: dict[str, Any], ref: Any, context: str) -> str:
    if not isinstance(ref, str) or "." not in ref:
        raise TokenBuildError(f"Invalid palette reference '{ref}' in {context}")
    parts = ref.strip().split(".")
    if len(parts) != 2 or not parts[0] or not parts[1]:
        raise TokenBuildError(f"Invalid palette reference '{ref}' in {context}")
    family, step = parts

    palette = _require_mapping(tokens.get("palette"), "palette")
    steps = _require_mapping(palette.get(family), f"palette.{family}")
    if step not in steps:
        raise TokenBuildError(f"Missing palette step '{family}.{step}' referenced by {context}")
    return _normalize_hex(steps[step], f"{context} -> palette.{family}.{step}")


def relative_luminance(hex_color: str) -> float:
    normalized = _normalize_hex(hex_color, "relative_luminance")
    channels = [int(normalized[i : i + 2], 16) / 255.0 for i in (1, 3, 5)]
    linearized = [
        c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
        for c in channels
    ]
    return 0.2126 * linearized[0] + 0.7152 * linearized[1] + 0.0722 * linearized[2]


def contrast_ratio(hex_a: str, hex_b: str) -> float:
    lum_a = relative_luminance(hex_a)
    lum_b = relative_luminance(hex_b)
    lighter = max(lum_a, lum_b)
    darker = min(lum_a, lum_b)
    return (lighter + 0.05) / (darker + 0.05)


def evaluate_contrast(tokens: dict[str, Any]) -> list[ContrastRow]:
    semantic = _require_mapping(tokens.get("semantic"), "semantic")
    evaluated: list[ContrastRow] = []

    for mode in ("light", "dark"):
        mode_map = _require_mapping(semantic.get(mode), f"semantic.{mode}")
        for fg_key, bg_key, required in CONTRAST_PAIRS:
            if fg_key not in mode_map:
                raise TokenBuildError(f"Missing semantic.{mode}.{fg_key}")
            if bg_key not in mode_map:
                raise TokenBuildError(f"Missing semantic.{mode}.{bg_key}")
            fg_hex = resolve_palette_hex(tokens, mode_map[fg_key], f"semantic.{mode}.{fg_key}")
            bg_hex = resolve_palette_hex(tokens, mode_map[bg_key], f"semantic.{mode}.{bg_key}")
            ratio = contrast_ratio(fg_hex, bg_hex)
            evaluated.append(
                ContrastRow(
                    mode=mode,
                    fg_token=fg_key,
                    bg_token=bg_key,
                    fg_hex=fg_hex,
                    bg_hex=bg_hex,
                    ratio=ratio,
                    required=required,
                    passed=ratio >= required,
                )
            )
    return evaluated


def render_contrast_markdown(rows: list[ContrastRow]) -> str:
    lines = [
        "# Token contrast report (generated)",
        "",
        "WCAG 2.2 AA thresholds. Generated by `tools/build_tokens.py`; do not edit.",
        "",
        "| Mode | Foreground | Background | Ratio | Need | Result |",
        "|---|---|---|---:|---:|---|",
    ]
    for row in rows:
        status = "PASS" if row.passed else "FAIL"
        lines.append(
            f"| {row.mode} | {row.fg_token} `{row.fg_hex}` | "
            f"{row.bg_token} `{row.bg_hex}` | {row.ratio:.2f} | {row.required:g} | {status} |"
        )
    return "\n".join(lines) + "\n"


def _semantic_css_vars(tokens: dict[str, Any], mode: str) -> list[str]:
    semantic = _require_mapping(tokens.get("semantic"), "semantic")
    mode_map = _require_mapping(semantic.get(mode), f"semantic.{mode}")
    out: list[str] = []
    for key, ref in mode_map.items():
        css_name = key.replace(".", "-")
        hex_val = resolve_palette_hex(tokens, ref, f"semantic.{mode}.{key}")
        out.append(f"  --cc-{css_name}:{hex_val};")
    return out


def render_css(tokens: dict[str, Any]) -> str:
    palette = _require_mapping(tokens.get("palette"), "palette")
    radius = _require_mapping(tokens.get("radius"), "radius")
    space = _require_list(tokens.get("space"), "space")
    elevation = _require_mapping(tokens.get("elevation"), "elevation")
    motion = _require_mapping(tokens.get("motion"), "motion")
    border = _require_mapping(tokens.get("border"), "border")
    icon = _require_mapping(tokens.get("icon"), "icon")
    breakpoints = _require_mapping(tokens.get("breakpoints"), "breakpoints")
    type_cfg = _require_mapping(tokens.get("type"), "type")
    latin_cfg = _require_mapping(type_cfg.get("latin"), "type.latin")
    urdu_cfg = _require_mapping(type_cfg.get("urdu"), "type.urdu")
    layout = _require_mapping(tokens.get("layout"), "layout")

    latin_text = _css_escape_single(latin_cfg.get("text"), "type.latin.text")
    latin_display = _css_escape_single(latin_cfg.get("display"), "type.latin.display")
    latin_mono = _css_escape_single(latin_cfg.get("mono"), "type.latin.mono")
    urdu_family = _css_escape_single(urdu_cfg.get("family"), "type.urdu.family")
    easing = _css_escape_single(motion.get("easing"), "motion.easing")

    lines: list[str] = [
        "/* Generated by tools/build_tokens.py from design/tokens.json. Do not edit. */",
        ":root{",
    ]

    for fam, steps in palette.items():
        step_map = _require_mapping(steps, f"palette.{fam}")
        fam_clean = fam.strip()
        for step_key, raw_hex in step_map.items():
            hex_val = _normalize_hex(raw_hex, f"palette.{fam}.{step_key}")
            lines.append(f"  --cc-{fam_clean}-{step_key.strip()}:{hex_val};")

    lines.extend(_semantic_css_vars(tokens, "light"))

    for k, v in radius.items():
        if not isinstance(v, (int, float)) or isinstance(v, bool):
            raise TokenBuildError(f"Invalid radius value for '{k}'")
        lines.append(f"  --cc-radius-{k.strip()}:{v}px;")

    for idx, v in enumerate(space):
        if not isinstance(v, (int, float)) or isinstance(v, bool):
            raise TokenBuildError(f"Invalid space value at index {idx}")
        lines.append(f"  --cc-space-{idx}:{v}px;")

    for k, v in elevation.items():
        if not isinstance(v, str) or not v.strip():
            raise TokenBuildError(f"Invalid elevation value for '{k}'")
        lines.append(f"  --cc-elev-{k.strip()}:{v.strip()};")

    for k, v in motion.items():
        if isinstance(v, int) and not isinstance(v, bool):
            lines.append(f"  --cc-motion-{k.strip()}:{v}ms;")

    lines.extend(
        [
            f"  --cc-ease:{easing};",
            f"  --cc-font:'{latin_text}',system-ui,'Segoe UI',Arial,sans-serif;",
            f"  --cc-font-display:'{latin_display}','{latin_text}',system-ui,sans-serif;",
            f"  --cc-font-urdu:'{urdu_family}','Noto Naskh Arabic','Noto Sans Arabic',system-ui,serif;",
            f"  --cc-font-mono:{latin_mono};",
        ]
    )

    for k, v in layout.items():
        if not isinstance(v, (int, float)) or isinstance(v, bool):
            raise TokenBuildError(f"Invalid layout value for '{k}'")
        lines.append(f"  --cc-layout-{k.strip()}:{v}px;")

    for k, v in border.items():
        if not isinstance(v, (int, float)) or isinstance(v, bool) or v < 0:
            raise TokenBuildError(f"Invalid border width for '{k}'")
        lines.append(f"  --cc-border-width-{k.strip()}:{v}px;")
    for k, v in icon.items():
        if not isinstance(v, (int, float)) or isinstance(v, bool) or v <= 0:
            raise TokenBuildError(f"Invalid icon size for '{k}'")
        lines.append(f"  --cc-icon-{k.strip()}:{v}px;")
    for k, v in breakpoints.items():
        if not isinstance(v, (int, float)) or isinstance(v, bool) or v < 0:
            raise TokenBuildError(f"Invalid breakpoint for '{k}'")
        lines.append(f"  --cc-breakpoint-{k.strip()}:{v}px;")

    scale = _require_mapping(type_cfg.get("scale"), "type.scale")
    for name, entry in scale.items():
        size, line, weight, tracking = _type_entry(name, entry, tokens)
        lines.append(f"  --cc-type-{name}-size:{size:g}px;")
        lines.append(f"  --cc-type-{name}-line:{line:g};")
        lines.append(f"  --cc-type-{name}-weight:{weight};")
        lines.append(f"  --cc-type-{name}-tracking:{tracking:g}px;")

    lines.append("}")
    lines.append("[data-theme=dark]{")
    lines.extend(_semantic_css_vars(tokens, "dark"))
    lines.append("}")
    lines.append("@media (prefers-color-scheme:dark){:root:not([data-theme=light]){")
    lines.extend(_semantic_css_vars(tokens, "dark"))
    lines.append("}}")
    lines.append(
        "@media (prefers-reduced-motion:reduce){:root{--cc-motion-fast:0ms;--cc-motion-base:0ms;--cc-motion-slow:0ms}}"
    )
    lines.append("[dir=rtl]{font-family:var(--cc-font-urdu);line-height:2}")
    return "\n".join(lines) + "\n"


def render_dart(tokens: dict[str, Any]) -> str:
    palette = _require_mapping(tokens.get("palette"), "palette")
    semantic = _require_mapping(tokens.get("semantic"), "semantic")
    space = _require_list(tokens.get("space"), "space")
    radius = _require_mapping(tokens.get("radius"), "radius")
    layout = _require_mapping(tokens.get("layout"), "layout")
    type_cfg = _require_mapping(tokens.get("type"), "type")
    latin_cfg = _require_mapping(type_cfg.get("latin"), "type.latin")
    urdu_cfg = _require_mapping(type_cfg.get("urdu"), "type.urdu")
    latin_text = _css_escape_single(latin_cfg.get("text"), "type.latin.text")
    latin_display = _css_escape_single(latin_cfg.get("display"), "type.latin.display")
    lat_mono_raw = _css_escape_single(latin_cfg.get("mono"), "type.latin.mono")
    urdu_family = _css_escape_single(urdu_cfg.get("family"), "type.urdu.family")

    lines: list[str] = [
        "// GENERATED by tools/build_tokens.py from design/tokens.json. Do not edit.",
        "import 'package:flutter/painting.dart';",
        "",
        "abstract final class CcPalette {",
    ]

    for fam, steps in palette.items():
        step_map = _require_mapping(steps, f"palette.{fam}")
        for step_key, raw_hex in step_map.items():
            hex_val = _normalize_hex(raw_hex, f"palette.{fam}.{step_key}")
            ident = _dart_ident(f"{fam}_{step_key}")
            lines.append(f"  static const {ident} = {_dart_color(hex_val)};")

    lines.append("}")
    lines.append("")

    lines.append("abstract final class CcType {")
    lines.append(f"  static const String latinFamily = '{latin_text}';")
    lines.append(f"  static const String displayFamily = '{latin_display}';")
    lines.append(f"  static const String monoFamily = '{lat_mono_raw}';")
    lines.append(f"  static const String urduFamily = '{urdu_family}';")
    fallbacks = _require_list(urdu_cfg.get("fallbacks", []), "type.urdu.fallbacks")
    lines.append("  static const List<String> urduFallbacks = <String>[")
    for fallback in fallbacks:
        if not isinstance(fallback, str) or not fallback.strip():
            raise TokenBuildError("type.urdu.fallbacks entries must be non-empty strings")
        lines.append(f"    '{_css_escape_single(fallback, 'type.urdu.fallbacks')}',")
    lines.append("  ];")
    urdu_line = urdu_cfg.get("lineHeight")
    urdu_min = urdu_cfg.get("minSize")
    if not isinstance(urdu_line, (int, float)) or isinstance(urdu_line, bool):
        raise TokenBuildError("type.urdu.lineHeight must be a number")
    if not isinstance(urdu_min, (int, float)) or isinstance(urdu_min, bool):
        raise TokenBuildError("type.urdu.minSize must be a number")
    lines.append(f"  static const double urduLineHeight = {urdu_line:g};")
    lines.append(f"  static const double urduMinimumSize = {urdu_min:g};")
    lines.append("}")
    lines.append("")

    lines.append("abstract final class CcTypeScale {")
    scale = _require_mapping(type_cfg.get("scale"), "type.scale")
    for name, entry in scale.items():
        size, line, weight, tracking = _type_entry(name, entry, tokens)
        ident = _dart_ident(name)
        lines.append(f"  static const double {ident}Size = {size:g};")
        lines.append(f"  static const double {ident}Line = {line:g};")
        lines.append(f"  static const double {ident}Tracking = {tracking:g};")
        lines.append(f"  static const FontWeight {ident}Weight = FontWeight.w{_font_weight(weight)};")
    lines.append("}")
    lines.append("")

    border = _require_mapping(tokens.get("border"), "border")
    lines.append("abstract final class CcBorderWidth {")
    for k, val in border.items():
        if not isinstance(val, (int, float)) or isinstance(val, bool) or val < 0:
            raise TokenBuildError(f"Invalid border width for '{k}'")
        lines.append(f"  static const double {_dart_ident(k)} = {val:g};")
    lines.append("}")
    lines.append("")

    icons = _require_mapping(tokens.get("icon"), "icon")
    lines.append("abstract final class CcIconSize {")
    for k, val in icons.items():
        if not isinstance(val, (int, float)) or isinstance(val, bool) or val <= 0:
            raise TokenBuildError(f"Invalid icon size for '{k}'")
        lines.append(f"  static const double {_dart_ident(k)} = {val:g};")
    lines.append("}")
    lines.append("")

    motion_cfg = _require_mapping(tokens.get("motion"), "motion")
    lines.append("abstract final class CcMotion {")
    for k, val in motion_cfg.items():
        if isinstance(val, int) and not isinstance(val, bool):
            lines.append(f"  static const int {_dart_ident(k)}Ms = {val};")
    points = _require_list(motion_cfg.get("easingPoints"), "motion.easingPoints")
    if len(points) != 4 or not all(isinstance(p, (int, float)) and not isinstance(p, bool) for p in points):
        raise TokenBuildError("motion.easingPoints must be four numbers")
    lines.append(
        "  static const List<double> easingPoints = <double>[" +
        ", ".join(f"{p:g}" for p in points) + "];"
    )
    lines.append("}")
    lines.append("")

    breakpoints = _require_mapping(tokens.get("breakpoints"), "breakpoints")
    lines.append("abstract final class CcBreakpoints {")
    for k, val in breakpoints.items():
        if not isinstance(val, (int, float)) or isinstance(val, bool) or val < 0:
            raise TokenBuildError(f"Invalid breakpoint for '{k}'")
        lines.append(f"  static const double {_dart_ident(k)} = {val:g};")
    lines.append("}")
    lines.append("")

    for mode in ("light", "dark"):
        mode_map = _require_mapping(semantic.get(mode), f"semantic.{mode}")
        class_name = f"Cc{mode.capitalize()}Colors"
        lines.append(f"abstract final class {class_name} {{")
        for token_key, ref in mode_map.items():
            hex_val = resolve_palette_hex(tokens, ref, f"semantic.{mode}.{token_key}")
            ident = _dart_ident(token_key)
            lines.append(f"  static const {ident} = {_dart_color(hex_val)};")
        lines.append("}")
        lines.append("")

    lines.append("abstract final class CcSpace {")
    for idx, val in enumerate(space):
        if not isinstance(val, (int, float)) or isinstance(val, bool):
            raise TokenBuildError(f"Invalid space value at index {idx}")
        lines.append(f"  static const double s{idx} = {val};")
    lines.append("}")
    lines.append("")

    lines.append("abstract final class CcRadius {")
    for k, val in radius.items():
        if not isinstance(val, (int, float)) or isinstance(val, bool):
            raise TokenBuildError(f"Invalid radius value for '{k}'")
        ident = _dart_ident(k)
        lines.append(f"  static const double {ident} = {val};")
    lines.append("}")
    lines.append("")

    lines.append("abstract final class CcLayout {")
    for k, val in layout.items():
        if not isinstance(v := val, (int, float)) or isinstance(v, bool):
            raise TokenBuildError(f"Invalid layout value for '{k}'")
        ident = _dart_ident(k)
        lines.append(f"  static const double {ident} = {v};")
    lines.append("}")

    return "\n".join(lines) + "\n"


def _write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Build design tokens and check WCAG contrast.")
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path(__file__).resolve().parents[1],
        help="Repository root path (defaults to parent of tools/).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Validate tokens and contrast without writing generated files.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    root: Path = args.repo_root.resolve()
    tokens_path = root / "design/tokens.json"

    try:
        raw_text = tokens_path.read_text(encoding="utf-8")
        tokens = _require_mapping(json.loads(raw_text), "root")
        rows = evaluate_contrast(tokens)
        md_content = render_contrast_markdown(rows)
        css_content = render_css(tokens)
        dart_content = render_dart(tokens)
    except (OSError, json.JSONDecodeError, TokenBuildError) as exc:
        print(f"TOKEN BUILD ERROR: {exc}", file=sys.stderr)
        return 1

    failures = [r for r in rows if not r.passed]

    generated = (
        (root / "docs/design/TOKENS_CONTRAST.md", md_content),
        (root / "design/tokens.css", css_content),
        (root / "packages/ui_kit/lib/src/tokens.g.dart", dart_content),
    )

    if args.check:
        stale = [
            str(path.relative_to(root))
            for path, expected in generated
            if not path.exists() or path.read_text(encoding="utf-8") != expected
        ]
        if stale:
            for name in stale:
                print(f"STALE {name}; run python tools/build_tokens.py", file=sys.stderr)
            return 1
    else:
        for path, content in generated:
            _write_text(path, content)

    if failures:
        for row in failures:
            print(
                f"CONTRAST FAIL [{row.mode}] {row.fg_token} ({row.fg_hex}) on "
                f"{row.bg_token} ({row.bg_hex}): {row.ratio:.2f} < {row.required:g}",
                file=sys.stderr,
            )
        return 1

    mode_label = "checked" if args.check else "css+dart generated"
    print(f"tokens ok: {len(rows)} contrast checks passed; {mode_label}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
