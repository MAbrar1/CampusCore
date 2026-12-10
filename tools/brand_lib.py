"""Vector brand primitives: mark, outlined wordmarks (Latin + Urdu), lockups. Pure SVG output."""
from __future__ import annotations
import io
from pathlib import Path
import uharfbuzz as hb
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

INTER = "/usr/share/fonts/opentype/inter/InterDisplay-{w}.otf"
NASTALIQ = "/home/claude/fontcache/node_modules/@fontsource/noto-nastaliq-urdu/files/noto-nastaliq-urdu-arabic-{w}-normal.woff"

PAL = dict(ink="#06201C", emerald="#0B6B58", emerald_mid="#0F8A70", mint="#DDF5EC", gold="#D4A63A",
           gold_light="#F0CF7A", gold_deep="#8A6410", ivory="#FBF9F4", white="#FFFFFF")


def _font_bytes(path: str) -> bytes:
    f = TTFont(path)
    f.flavor = None
    b = io.BytesIO(); f.save(b); return b.getvalue()


def outline(text: str, font_path: str, size: float, x: float = 0, y: float = 0, rtl: bool = False,
            letter_spacing: float = 0.0) -> tuple[str, float]:
    """Return (svg path d, advance width) for text outlined at font size `size` with baseline at y."""
    data = _font_bytes(font_path)
    face = hb.Face(data); font = hb.Font(face)
    buf = hb.Buffer(); buf.add_str(text); buf.guess_segment_properties()
    if rtl:
        buf.direction = "rtl"
    hb.shape(font, buf, {"kern": True, "liga": True})
    tt = TTFont(io.BytesIO(data)); gs = tt.getGlyphSet(); order = tt.getGlyphOrder()
    upem = tt["head"].unitsPerEm; s = size / upem
    pen = SVGPathPen(gs); cx = x
    for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
        name = order[info.codepoint]
        tp = TransformPen(pen, (s, 0, 0, -s, cx + pos.x_offset * s, y - pos.y_offset * s))
        gs[name].draw(tp)
        cx += pos.x_advance * s + letter_spacing
    return pen.getCommands(), cx - x


def mark_tile(uid: str = "m", rx: float = 30) -> str:
    """The CampusCore mark on a 128x128 tile: open double ring (C) around a core."""
    return f'''<defs>
<linearGradient id="{uid}g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{PAL['emerald_mid']}"/><stop offset="1" stop-color="{PAL['ink']}"/></linearGradient>
</defs>
<rect width="128" height="128" rx="{rx}" fill="url(#{uid}g)"/>
{mark_glyph(PAL['white'], PAL['gold_light'], PAL['white'])}'''


def _arc(r: float, a0: float, a1: float, cx=64, cy=64) -> str:
    import math
    p = lambda a: (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
    (x0, y0), (x1, y1) = p(a0), p(a1)
    return f"M{x0:.2f} {y0:.2f}A{r} {r} 0 1 0 {x1:.2f} {y1:.2f}"


def mark_glyph(outer: str, inner: str, core: str) -> str:
    # Outer ring opens to the right (+-42deg); inner ring (gold) opens +-52deg; core dot at centre.
    return (f'<path d="{_arc(38, -42, 42)}" fill="none" stroke="{outer}" stroke-width="12" stroke-linecap="round"/>'
            f'<path d="{_arc(22, -52, 52)}" fill="none" stroke="{inner}" stroke-width="6" stroke-linecap="round"/>'
            f'<circle cx="64" cy="64" r="7" fill="{core}"/>')


def svg(w: float, h: float, body: str, bg: str | None = None, title: str = "CampusCore") -> str:
    r = f'<rect width="{w}" height="{h}" fill="{bg}"/>' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w:g} {h:g}" width="{w:g}" height="{h:g}" role="img" aria-label="{title}">'
            f'<title>{title}</title>{r}{body}</svg>')


def wordmark(size: float, c1: str, c2: str, x=0, y=0) -> tuple[str, float]:
    d1, w1 = outline("Campus", INTER.format(w="SemiBold"), size, x, y, letter_spacing=-size * 0.012)
    d2, w2 = outline("Core", INTER.format(w="ExtraBold"), size, x + w1 + size * 0.02, y, letter_spacing=-size * 0.012)
    return f'<path d="{d1}" fill="{c1}"/><path d="{d2}" fill="{c2}"/>', w1 + w2 + size * 0.02


def urdu(size: float, color: str, x=0, y=0) -> tuple[str, float]:
    d, w = outline("کیمپس کور", NASTALIQ.format(w="700"), size, x, y, rtl=True)
    return f'<path d="{d}" fill="{color}"/>', w


def horizontal(dark: bool, mark_only_tile=True) -> str:
    """Horizontal lockup: tile + wordmark. 640x168 canvas."""
    c1, c2 = (PAL["white"], PAL["gold_light"]) if dark else (PAL["ink"], PAL["emerald"])
    wm, w = wordmark(78, c1, c2, 0, 0)
    tile = f'<g transform="translate(0 0) scale(1.1875)">{mark_tile("h"+("d" if dark else "l"))}</g>'
    body = f'{tile}<g transform="translate(176 100)">{wm}</g>'
    return svg(176 + w + 8, 152, body, title="CampusCore")


def stacked(dark: bool) -> str:
    c1, c2 = (PAL["white"], PAL["gold_light"]) if dark else (PAL["ink"], PAL["emerald"])
    wm, w = wordmark(64, c1, c2, 0, 0)
    tile = f'<g transform="translate({(w-136)/2:.1f} 0) scale(1.0625)">{mark_tile("s"+("d" if dark else "l"))}</g>'
    return svg(w, 236, f'{tile}<g transform="translate(0 204)">{wm}</g>')


def wordmark_only(dark: bool) -> str:
    c1, c2 = (PAL["white"], PAL["gold_light"]) if dark else (PAL["ink"], PAL["emerald"])
    wm, w = wordmark(72, c1, c2, 0, 0)
    return svg(w, 96, f'<g transform="translate(0 72)">{wm}</g>')


def bilingual(dark: bool) -> str:
    c1, c2 = (PAL["white"], PAL["gold_light"]) if dark else (PAL["ink"], PAL["emerald"])
    wm, w = wordmark(64, c1, c2, 0, 0)
    ur, uw = urdu(30, c2)
    tile = f'<g transform="scale(1.0625)">{mark_tile("b"+("d" if dark else "l"))}</g>'
    return svg(160 + max(w, uw), 184, f'{tile}<g transform="translate(160 62)">{wm}</g><g transform="translate(160 164)">{ur}</g>')


def mono(color: str) -> str:
    return svg(128, 128, mark_glyph(color, color, color), title="CampusCore mark")


def app_icon() -> str:
    return svg(128, 128, mark_tile("ai", rx=0), title="CampusCore app icon")   # full-bleed; OS applies the mask


def favicon() -> str:
    return svg(128, 128, mark_tile("fv", rx=28), title="CampusCore")
