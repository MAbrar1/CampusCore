"""Vector brand primitives: mark, outlined wordmarks (Latin + Urdu), lockups. Pure SVG output."""

from __future__ import annotations

import io
import math
from dataclasses import dataclass, field
from pathlib import Path
from typing import Final
from xml.sax.saxutils import escape

import uharfbuzz as hb
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

_FONT_ROOT: Final[Path] = (
    Path(__file__).resolve().parents[1] / "packages" / "ui_kit" / "lib" / "fonts"
)
DEFAULT_INTER_TEMPLATE: Final[str] = str(_FONT_ROOT / "Inter" / "Inter-{w}.ttf")
DEFAULT_NASTALIQ_TEMPLATE: Final[str] = str(
    _FONT_ROOT / "NotoNastaliqUrdu" / "NotoNastaliqUrdu-{w}.ttf"
)

DEFAULT_PALETTE: Final[dict[str, str]] = {
    "ink": "#06201C",
    "emerald": "#0B6B58",
    "emerald_mid": "#0F8A70",
    "mint": "#DDF5EC",
    "gold": "#D4A63A",
    "gold_light": "#F0CF7A",
    "gold_deep": "#8A6410",
    "ivory": "#FBF9F4",
    "white": "#FFFFFF",
}


@dataclass(frozen=True)
class BrandFonts:
    """Font templates for Latin and Urdu wordmark outlining."""

    inter_template: str = DEFAULT_INTER_TEMPLATE
    nastaliq_template: str = DEFAULT_NASTALIQ_TEMPLATE
    inter_semi_bold: str = "SemiBold"
    inter_bold: str = "Bold"
    nastaliq_weight: str = "Bold"

    def resolve_inter(self, weight: str) -> Path:
        return Path(self.inter_template.format(w=weight))

    def resolve_nastaliq(self, weight: str | None = None) -> Path:
        w = weight or self.nastaliq_weight
        return Path(self.nastaliq_template.format(w=w))


@dataclass(frozen=True)
class _LoadedFont:
    font_bytes: bytes
    tt_font: TTFont
    hb_font: hb.Font
    units_per_em: int
    glyph_order: list[str]


class BrandPrimitives:
    """Deterministic vector generator for CampusCore marks, wordmarks, and lockups."""

    def __init__(
        self,
        palette: dict[str, str] | None = None,
        fonts: BrandFonts | None = None,
    ) -> None:
        self.palette: dict[str, str] = {**DEFAULT_PALETTE, **(palette or {})}
        self.fonts: BrandFonts = fonts or BrandFonts()
        self._font_cache: dict[str, _LoadedFont] = {}

    def _load_font(self, font_path: str | Path) -> _LoadedFont:
        path = Path(font_path)
        cache_key = str(path.resolve())
        cached = self._font_cache.get(cache_key)
        if cached is not None:
            return cached

        if not path.is_file():
            raise FileNotFoundError(f"Font file not found: {path}")

        tt = TTFont(str(path))
        # Normalize webfont flavors (e.g., WOFF/WOFF2) to sfnt bytes for HarfBuzz.
        tt.flavor = None
        buf = io.BytesIO()
        tt.save(buf)
        raw_bytes = buf.getvalue()

        face = hb.Face(raw_bytes)
        hb_font = hb.Font(face)
        upem = int(tt["head"].unitsPerEm)
        if upem <= 0:
            raise ValueError(f"Invalid unitsPerEm ({upem}) in font: {path}")

        loaded = _LoadedFont(
            font_bytes=raw_bytes,
            tt_font=TTFont(io.BytesIO(raw_bytes)),
            hb_font=hb_font,
            units_per_em=upem,
            glyph_order=list(tt.getGlyphOrder()),
        )
        self._font_cache[cache_key] = loaded
        return loaded

    def outline(
        self,
        text: str,
        font_path: str | Path,
        size: float,
        x: float = 0.0,
        y: float = 0.0,
        *,
        rtl: bool = False,
        letter_spacing: float = 0.0,
    ) -> tuple[str, float]:
        """Return (svg path d, advance width) for text outlined at `size` with baseline at `y`."""
        if not isinstance(text, str) or text == "":
            raise ValueError("text must be a non-empty string")
        if size <= 0 or not math.isfinite(size):
            raise ValueError("size must be a positive finite number")

        loaded = self._load_font(font_path)
        hb_buf = hb.Buffer()
        hb_buf.add_str(text)
        hb_buf.guess_segment_properties()
        if rtl:
            hb_buf.direction = "rtl"

        hb.shape(loaded.hb_font, hb_buf, {"kern": True, "liga": True})

        glyph_set = loaded.tt_font.getGlyphSet()
        scale = size / loaded.units_per_em
        pen = SVGPathPen(glyph_set)
        cursor_x = float(x)
        cursor_y = float(y)

        for info, pos in zip(hb_buf.glyph_infos, hb_buf.glyph_positions):
            if info.codepoint >= len(loaded.glyph_order):
                continue
            glyph_name = loaded.glyph_order[info.codepoint]
            if glyph_name not in glyph_set:
                continue

            tx = cursor_x + pos.x_offset * scale
            ty = cursor_y - pos.y_offset * scale
            transform = TransformPen(pen, (scale, 0.0, 0.0, -scale, tx, ty))
            glyph_set[glyph_name].draw(transform)

            cursor_x += pos.x_advance * scale + letter_spacing
            cursor_y -= pos.y_advance * scale

        advance_width = max(0.0, cursor_x - float(x))
        return pen.getCommands(), advance_width

    @staticmethod
    def _arc(
        radius: float,
        start_deg: float,
        end_deg: float,
        cx: float = 64.0,
        cy: float = 64.0,
    ) -> str:
        def point(deg: float) -> tuple[float, float]:
            rad = math.radians(deg)
            return (cx + radius * math.cos(rad), cy + radius * math.sin(rad))

        x0, y0 = point(start_deg)
        x1, y1 = point(end_deg)
        return f"M{x0:.2f} {y0:.2f}A{radius:g} {radius:g} 0 1 0 {x1:.2f} {y1:.2f}"

    def mark_glyph(self, outer: str, inner: str, core: str) -> str:
        """Render the open double-ring ('C') mark with central core dot on a 128x128 grid."""
        outer_arc = self._arc(38.0, -42.0, 42.0)
        inner_arc = self._arc(22.0, -52.0, 52.0)
        return (
            f'<path d="{outer_arc}" fill="none" stroke="{outer}" '
            f'stroke-width="12" stroke-linecap="round"/>'
            f'<path d="{inner_arc}" fill="none" stroke="{inner}" '
            f'stroke-width="6" stroke-linecap="round"/>'
            f'<circle cx="64" cy="64" r="7" fill="{core}"/>'
        )

    def mark_tile(self, uid: str = "m", rx: float = 30.0) -> str:
        """Render the CampusCore mark on a 128x128 gradient tile."""
        safe_uid = "".join(ch for ch in uid if ch.isalnum() or ch in ("_", "-")) or "m"
        grad_id = f"{safe_uid}g"
        return (
            f"<defs>"
            f'<linearGradient id="{grad_id}" x1="0" y1="0" x2="1" y2="1">'
            f'<stop offset="0" stop-color="{self.palette["emerald_mid"]}"/>'
            f'<stop offset="1" stop-color="{self.palette["ink"]}"/>'
            f"</linearGradient>"
            f"</defs>"
            f'<rect width="128" height="128" rx="{rx:g}" fill="url(#{grad_id})"/>'
            f"{self.mark_glyph(self.palette['white'], self.palette['gold_light'], self.palette['white'])}"
        )

    @staticmethod
    def svg(
        width: float,
        height: float,
        body: str,
        bg: str | None = None,
        title: str = "CampusCore",
    ) -> str:
        """Wrap SVG body content in a responsive, accessible <svg> root."""
        safe_title = escape(title, entities={'"': "&quot;"})
        bg_rect = f'<rect width="{width:g}" height="{height:g}" fill="{bg}"/>' if bg else ""
        return (
            f'<svg xmlns="http://www.w3.org/2000/svg" '
            f'viewBox="0 0 {width:g} {height:g}" '
            f'width="{width:g}" height="{height:g}" '
            f'role="img" aria-label="{safe_title}">'
            f"<title>{safe_title}</title>{bg_rect}{body}</svg>"
        )

    def wordmark(
        self,
        size: float,
        primary_color: str,
        accent_color: str,
        x: float = 0.0,
        y: float = 0.0,
    ) -> tuple[str, float]:
        """Outline 'CampusCore' with SemiBold 'Campus' and Bold 'Core'."""
        tracking = -size * 0.012
        gap = size * 0.02
        d1, w1 = self.outline(
            "Campus",
            self.fonts.resolve_inter(self.fonts.inter_semi_bold),
            size,
            x,
            y,
            rtl=False,
            letter_spacing=tracking,
        )
        d2, w2 = self.outline(
            "Core",
            self.fonts.resolve_inter(self.fonts.inter_bold),
            size,
            x + w1 + gap,
            y,
            rtl=False,
            letter_spacing=tracking,
        )
        markup = (
            f'<path d="{d1}" fill="{primary_color}"/>'
            f'<path d="{d2}" fill="{accent_color}"/>'
        )
        return markup, w1 + w2 + gap

    def urdu(
        self,
        size: float,
        color: str,
        x: float = 0.0,
        y: float = 0.0,
        text: str = "کیمپس کور",
    ) -> tuple[str, float]:
        """Outline RTL Urdu wordmark ('کیمپس کور') using Noto Nastaliq Urdu."""
        d, width = self.outline(
            text,
            self.fonts.resolve_nastaliq(),
            size,
            x,
            y,
            rtl=True,
        )
        return f'<path d="{d}" fill="{color}"/>', width

    def _pair_colors(self, dark: bool) -> tuple[str, str]:
        if dark:
            return self.palette["white"], self.palette["gold_light"]
        return self.palette["ink"], self.palette["emerald"]

    def horizontal(self, dark: bool) -> str:
        """Horizontal lockup: tile + wordmark."""
        c1, c2 = self._pair_colors(dark)
        wm, wm_width = self.wordmark(78.0, c1, c2, 0.0, 0.0)
        mode_tag = "hd" if dark else "hl"
        tile = f'<g transform="translate(0 0) scale(1.1875)">{self.mark_tile(mode_tag)}</g>'
        body = f'{tile}<g transform="translate(176 100)">{wm}</g>'
        canvas_w = math.ceil(176.0 + wm_width + 8.0)
        return self.svg(canvas_w, 152.0, body, title="CampusCore")

    def stacked(self, dark: bool) -> str:
        """Vertical stacked lockup: centered tile above wordmark."""
        c1, c2 = self._pair_colors(dark)
        wm, wm_width = self.wordmark(64.0, c1, c2, 0.0, 0.0)
        tile_span = 128.0 * 1.0625  # 136.0
        tile_x = max(0.0, (wm_width - tile_span) / 2.0)
        mode_tag = "sd" if dark else "sl"
        tile = f'<g transform="translate({tile_x:.1f} 0) scale(1.0625)">{self.mark_tile(mode_tag)}</g>'
        canvas_w = max(wm_width, tile_span)
        body = f'{tile}<g transform="translate(0 204)">{wm}</g>'
        return self.svg(canvas_w, 236.0, body, title="CampusCore")

    def wordmark_only(self, dark: bool) -> str:
        """Standalone Latin wordmark lockup."""
        c1, c2 = self._pair_colors(dark)
        wm, wm_width = self.wordmark(72.0, c1, c2, 0.0, 0.0)
        return self.svg(wm_width, 96.0, f'<g transform="translate(0 72)">{wm}</g>', title="CampusCore")

    def bilingual(self, dark: bool) -> str:
        """Bilingual lockup: tile + Latin wordmark + Urdu wordmark."""
        c1, c2 = self._pair_colors(dark)
        wm, wm_width = self.wordmark(64.0, c1, c2, 0.0, 0.0)
        ur, ur_width = self.urdu(30.0, c2, 0.0, 0.0)
        mode_tag = "bd" if dark else "bl"
        tile = f'<g transform="scale(1.0625)">{self.mark_tile(mode_tag)}</g>'
        text_width = max(wm_width, ur_width)
        canvas_w = math.ceil(160.0 + text_width + 8.0)
        body = (
            f"{tile}"
            f'<g transform="translate(160 62)">{wm}</g>'
            f'<g transform="translate(160 164)">{ur}</g>'
        )
        return self.svg(canvas_w, 184.0, body, title="CampusCore")

    def mono(self, color: str) -> str:
        """Single-color mark without background tile."""
        return self.svg(
            128.0,
            128.0,
            self.mark_glyph(color, color, color),
            title="CampusCore mark",
        )

    def app_icon(self) -> str:
        """Full-bleed 128x128 app icon (platform OS applies mask)."""
        return self.svg(
            128.0,
            128.0,
            self.mark_tile("ai", rx=0.0),
            title="CampusCore app icon",
        )

    def favicon(self) -> str:
        """Rounded-corner 128x128 favicon SVG."""
        return self.svg(
            128.0,
            128.0,
            self.mark_tile("fv", rx=28.0),
            title="CampusCore",
        )


_default_primitives = BrandPrimitives()


def outline(
    text: str,
    font_path: str,
    size: float,
    x: float = 0,
    y: float = 0,
    rtl: bool = False,
    letter_spacing: float = 0.0,
) -> tuple[str, float]:
    return _default_primitives.outline(
        text,
        font_path,
        size,
        x,
        y,
        rtl=rtl,
        letter_spacing=letter_spacing,
    )


def mark_tile(uid: str = "m", rx: float = 30) -> str:
    return _default_primitives.mark_tile(uid=uid, rx=rx)


def mark_glyph(outer: str, inner: str, core: str) -> str:
    return _default_primitives.mark_glyph(outer, inner, core)


def svg(
    w: float,
    h: float,
    body: str,
    bg: str | None = None,
    title: str = "CampusCore",
) -> str:
    return _default_primitives.svg(w, h, body, bg=bg, title=title)


def wordmark(size: float, c1: str, c2: str, x: float = 0, y: float = 0) -> tuple[str, float]:
    return _default_primitives.wordmark(size, c1, c2, x=x, y=y)


def urdu(size: float, color: str, x: float = 0, y: float = 0) -> tuple[str, float]:
    return _default_primitives.urdu(size, color, x=x, y=y)


def horizontal(dark: bool, mark_only_tile: bool = True) -> str:
    _ = mark_only_tile
    return _default_primitives.horizontal(dark)


def stacked(dark: bool) -> str:
    return _default_primitives.stacked(dark)


def wordmark_only(dark: bool) -> str:
    return _default_primitives.wordmark_only(dark)


def bilingual(dark: bool) -> str:
    return _default_primitives.bilingual(dark)


def mono(color: str) -> str:
    return _default_primitives.mono(color)


def app_icon() -> str:
    return _default_primitives.app_icon()


def favicon() -> str:
    return _default_primitives.favicon()
