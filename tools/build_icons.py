#!/usr/bin/env python3
"""CampusCore icon set: 24px grid, 1.75 stroke, round caps/joins, currentColor.
Builds svg/<name>.svg, sprite.svg, and icons.json deterministically.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Final

GRID_SIZE: Final[int] = 24
STROKE_WIDTH: Final[float] = 1.75
ICON_NAME_RE: Final[re.Pattern[str]] = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
COORDINATE_RE: Final[re.Pattern[str]] = re.compile(r"-?\d+(?:\.\d+)?")

ICONS: Final[dict[str, str]] = {
    "home": "M3.2 11.4 12 4l8.8 7.4M5.5 9.6V19.5h13V9.6M9.8 19.5v-5.2h4.4v5.2",
    "sparkle": "M12 2.8 14.1 8.9 20.2 11l-6.1 2.1L12 19.2l-2.1-6.1L3.8 11l6.1-2.1L12 2.8ZM18.6 15.8l.9 2.3 2.3.9-2.3.9-.9 2.3-.9-2.3-2.3-.9 2.3-.9.9-2.3Z",
    "banknote": "M2.8 6.5h18.4v11H2.8v-11ZM12 14.4a2.4 2.4 0 1 0 0-4.8 2.4 2.4 0 0 0 0 4.8ZM6.5 9.8h.01M17.5 14.2h.01",
    "mic": "M12 14.2a3.2 3.2 0 0 0 3.2-3.2V6.2a3.2 3.2 0 0 0-6.4 0V11a3.2 3.2 0 0 0 3.2 3.2ZM5.8 10.8a6.2 6.2 0 0 0 12.4 0M12 17v3.8M9 20.8h6",
    "send": "M3.2 11.2 20.8 3.5l-6.2 17-3.3-6.8-8.1-2.5ZM11.3 13.7 20.8 3.5",
    "vault": "M3.8 4.2h16.4v15.4H3.8V4.2ZM12 14.3a2.4 2.4 0 1 0 0-4.8 2.4 2.4 0 0 0 0 4.8ZM12 7v2.5M12 14.3V16.8M7.2 19.6v1.6M16.8 19.6v1.6",
    "list-check": "M3.8 6.5l1.6 1.6L8.2 5M3.8 12.2l1.6 1.6L8.2 10.7M3.8 17.9l1.6 1.6L8.2 16.4M11 6.8h9.2M11 12.5h9.2M11 18.2h9.2",
    "trend-up": "M3.2 17.2 9.5 11l3.8 3.8 7.5-7.6M15.2 7.2h5.6v5.6",
    "users": "M8.8 11.2a3.6 3.6 0 1 0 0-7.2 3.6 3.6 0 0 0 0 7.2ZM2.5 20.2c.4-3.4 3-5.4 6.3-5.4s5.9 2 6.3 5.4M15.8 4.4a3.6 3.6 0 0 1 0 6.6M17.6 15c2 .6 3.4 2.3 3.9 5.2",
    "user": "M12 11.8a4.1 4.1 0 1 0 0-8.2 4.1 4.1 0 0 0 0 8.2ZM4.2 20.4c.5-4.1 3.5-6.2 7.8-6.2s7.3 2.1 7.8 6.2",
    "school": "M2.8 9.6 12 4l9.2 5.6M5 10v9.5h14V10M9.8 19.5v-5h4.4v5M12 7.3h.01",
    "coins": "M11.5 8.2c4.4 0 8-1.4 8-3.1s-3.6-3.1-8-3.1-8 1.4-8 3.1 3.6 3.1 8 3.1ZM3.5 5.1v5.2c0 1.7 3.6 3.1 8 3.1s8-1.4 8-3.1V5.1M3.5 10.3v5.2c0 1.7 3.6 3.1 8 3.1s8-1.4 8-3.1v-5.2",
    "receipt": "M5.8 2.8h12.4v18.4l-3.1-2-3.1 2-3.1-2-3.1 2V2.8ZM8.8 7.8h6.4M8.8 11.8h6.4M8.8 15.8h3.6",
    "calendar-check": "M3.8 6.2h16.4V20.2H3.8V6.2ZM3.8 10.4h16.4M8 3.2v4.8M16 3.2v4.8M9 15.4l2.1 2.1 4.1-4.2",
    "book": "M12 6.4C10.4 4.8 7.8 4.2 4.2 4.2v14.2c3.6 0 6.2.6 7.8 2.2 1.6-1.6 4.2-2.2 7.8-2.2V4.2c-3.6 0-6.2.6-7.8 2.2ZM12 6.4v14.2",
    "cap": "M2.2 9.2 12 4.5l9.8 4.7L12 13.9 2.2 9.2ZM6.2 11.3v4.9c1.5 1.6 3.5 2.4 5.8 2.4s4.3-.8 5.8-2.4v-4.9M21.8 9.2v6.3",
    "message": "M3.8 4.8h16.4v11.4H9.6L4.8 20.4v-4.2H3.8V4.8ZM7.8 9.4h8.4M7.8 12.6h5.4",
    "bell": "M5.8 17.2v-6.4a6.2 6.2 0 1 1 12.4 0v6.4l1.6 2H4.2l1.6-2ZM9.8 20.8h4.4",
    "shield": "M12 2.8 4.4 5.9v5.7c0 4.7 3.1 8.3 7.6 9.9 4.5-1.6 7.6-5.2 7.6-9.9V5.9L12 2.8ZM8.9 12.1l2.2 2.2 4.2-4.3",
    "lock": "M5.8 10.8h12.4v9.4H5.8v-9.4ZM8.4 10.8V7.8a3.6 3.6 0 0 1 7.2 0v3M12 14.4v2.4",
    "key": "M14.6 9.8a4.6 4.6 0 1 0-4 4.56l1.4 1.4h2v2h2v2h3.6v-3.3l-5.5-5.5c.3-.4.5-.9.5-1.5ZM7.6 9h.01",
    "cloud": "M6.8 18.6h10.8a4.1 4.1 0 0 0 .6-8.15A6.2 6.2 0 0 0 6.4 9a4.8 4.8 0 0 0 .4 9.6Z",
    "cloud-off": "M2.8 2.8l18.4 18.4M8.2 6.2A6.2 6.2 0 0 1 18.2 10.5a4.1 4.1 0 0 1 2.4 6.7M17.6 18.6H6.8a4.8 4.8 0 0 1-1.5-8.7",
    "sync": "M20.2 10.8a8.2 8.2 0 0 0-14.3-4.6L4.2 8M4.2 3.8v4.2h4.2M3.8 13.2a8.2 8.2 0 0 0 14.3 4.6l1.7-1.8M19.8 20.2V16h-4.2",
    "server": "M3.8 4.2h16.4v6.2H3.8V4.2ZM3.8 13.6h16.4v6.2H3.8v-6.2ZM7.4 7.3h.01M7.4 16.7h.01M11 7.3h6.2M11 16.7h6.2",
    "laptop": "M4.8 4.8h14.4v10.4H4.8V4.8ZM2.4 19.2h19.2l-1.5-4H3.9l-1.5 4Z",
    "phone": "M6.8 2.8h10.4v18.4H6.8V2.8ZM10.8 18.2h2.4",
    "id-card": "M2.8 5.8h18.4v12.4H2.8V5.8ZM7.4 11.8a1.9 1.9 0 1 0 0-3.8 1.9 1.9 0 0 0 0 3.8ZM4.6 16c.3-1.7 1.4-2.5 2.8-2.5s2.5.8 2.8 2.5M13.2 9.8h5M13.2 13.6h3.2",
    "qr": "M3.8 3.8h6.4v6.4H3.8V3.8ZM13.8 3.8h6.4v6.4h-6.4V3.8ZM3.8 13.8h6.4v6.4H3.8v-6.4ZM13.8 13.8h2.6v2.6h-2.6v-2.6ZM19.2 13.8h.01M13.8 19.6h2.6M18.8 17v3.2",
    "printer": "M6.8 7.8V3.2h10.4v4.6M6.8 17.2H4.2v-8.4h15.6v8.4h-2.6M6.8 14h10.4v6.8H6.8V14Z",
    "chart": "M3.8 20.2V3.8M3.8 20.2h16.4M8 16.2v-4.2M12.2 16.2V8.2M16.4 16.2v-6.2",
    "pie": "M11.6 3.5v8.9h8.9A8.9 8.9 0 1 1 11.6 3.5ZM14.8 2.4a7.2 7.2 0 0 1 7.2 7.2h-7.2V2.4Z",
    "settings": "M12 15.1a3.1 3.1 0 1 0 0-6.2 3.1 3.1 0 0 0 0 6.2ZM19.2 12a7.2 7.2 0 0 0-.1-1.3l2-1.5-2-3.5-2.4.9a7.2 7.2 0 0 0-2.2-1.3L14 2.8h-4l-.4 2.5a7.2 7.2 0 0 0-2.2 1.3l-2.4-.9-2 3.5 2 1.5a7.2 7.2 0 0 0 0 2.6l-2 1.5 2 3.5 2.4-.9a7.2 7.2 0 0 0 2.2 1.3l.4 2.5h4l.4-2.5a7.2 7.2 0 0 0 2.2-1.3l2.4.9 2-3.5-2-1.5c.1-.4.1-.9.1-1.3Z",
    "search": "M10.8 18.2a7.4 7.4 0 1 0 0-14.8 7.4 7.4 0 0 0 0 14.8ZM20.8 20.8 16.1 16.1",
    "filter": "M3.8 4.8h16.4l-6.2 7.8v6.6l-4 1.6v-8.2L3.8 4.8Z",
    "plus": "M12 4.5v15M4.5 12h15",
    "check": "M4.5 12.6l4.8 4.8L19.5 7.2",
    "x": "M5.8 5.8l12.4 12.4M18.2 5.8 5.8 18.2",
    "alert": "M12 3.6 2.4 19.8h19.2L12 3.6ZM12 9.8v4.8M12 17.4h.01",
    "info": "M12 21.2a9.2 9.2 0 1 0 0-18.4 9.2 9.2 0 0 0 0 18.4ZM12 10.8v5.8M12 7.6h.01",
    "clock": "M12 21.2a9.2 9.2 0 1 0 0-18.4 9.2 9.2 0 0 0 0 18.4ZM12 6.8v5.4l3.6 2.1",
    "pin": "M12 21.2s6.8-5.9 6.8-11.4a6.8 6.8 0 0 0-13.6 0c0 5.5 6.8 11.4 6.8 11.4ZM12 12.2a2.4 2.4 0 1 0 0-4.8 2.4 2.4 0 0 0 0 4.8Z",
    "bus": "M4.8 3.8h14.4v13.4H4.8V3.8ZM4.8 11h14.4M8 20.2v-3M16 20.2v-3M8.4 14.2h.01M15.6 14.2h.01",
    "library": "M3.8 20.2V5.8M8.4 20.2V5.8M13 20.2V5.8M16.6 20.4l3.6-1.3L16.6 5.8l-1.4.5",
    "heart-pulse": "M12 20.2s-8.2-4.9-8.2-10.8a4.6 4.6 0 0 1 8.2-2.7 4.6 4.6 0 0 1 8.2 2.7c0 5.9-8.2 10.8-8.2 10.8ZM5.8 12h3.2l1.6-2.7 2.1 5.4L14.3 12h3.9",
    "file": "M5.8 2.8h8.4l5.4 5.4v13H5.8v-18.4ZM14.2 2.8v5.4h5.4M8.8 13h6.4M8.8 17h4.2",
    "download": "M12 3.8v11.6M7.2 10.8 12 15.6l4.8-4.8M4.8 20.2h14.4",
    "upload": "M12 16.2V4.6M7.2 9.4 12 4.6l4.8 4.8M4.8 20.2h14.4",
    "eye": "M2.2 12S5.8 5.2 12 5.2 21.8 12 21.8 12 18.2 18.8 12 18.8 2.2 12 2.2 12ZM12 15.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4Z",
    "palette": "M12 3.2a8.8 8.8 0 1 0 0 17.6c1.5 0 2.1-.9 1.7-2.1-.4-1.1.2-2.1 1.5-2.1h1.6a3.6 3.6 0 0 0 3.6-3.7C20.5 6.6 16.7 3.2 12 3.2ZM7.4 10.8h.01M10 7.4h.01M14.6 7.4h.01",
    "globe": "M12 21.2a9.2 9.2 0 1 0 0-18.4 9.2 9.2 0 0 0 0 18.4ZM2.8 12h18.4M12 2.8c2.6 2.6 4 5.7 4 9.2s-1.4 6.6-4 9.2c-2.6-2.6-4-5.7-4-9.2s1.4-6.6 4-9.2Z",
    "help": "M12 21.2a9.2 9.2 0 1 0 0-18.4 9.2 9.2 0 0 0 0 18.4ZM9.1 9.3a2.9 2.9 0 0 1 5.6 1c0 1.9-2.7 2.3-2.7 4.2M12 17.6h.01",
    "star": "M12 3.2l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17.2l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9L12 3.2Z",
    "trash": "M4.2 6.8h15.6M9.4 6.8V4.2h5.2v2.6M6.4 6.8l1 13.4h9.2l1-13.4M10 10.8v6.2M14 10.8v6.2",
    "edit": "M3.8 20.2l1.1-4.7L16.4 3.9a2.2 2.2 0 0 1 3.1 3.1L8 18.5l-4.2 1.7ZM14.2 6.1l3.7 3.7",
    "link": "M9.8 14.2a4.2 4.2 0 0 0 5.9 0l3.1-3.1a4.2 4.2 0 0 0-5.9-5.9l-1.1 1.1M14.2 9.8a4.2 4.2 0 0 0-5.9 0l-3.1 3.1a4.2 4.2 0 0 0 5.9 5.9l1.1-1.1",
    "database": "M12 8.2c4.4 0 8-1.4 8-3.1S16.4 2 12 2 4 3.4 4 5.1s3.6 3.1 8 3.1ZM4 5.1v13.8c0 1.7 3.6 3.1 8 3.1s8-1.4 8-3.1V5.1M4 12c0 1.7 3.6 3.1 8 3.1s8-1.4 8-3.1",
    "bolt": "M13.2 2.8 4.8 13.6h6.4L9.8 21.2l9.4-10.8h-6.4L13.2 2.8Z",
    "layers": "M12 3.2 2.8 8.4l9.2 5.2 9.2-5.2L12 3.2ZM2.8 12.6l9.2 5.2 9.2-5.2M2.8 16.8l9.2 5.2 9.2-5.2",
    "grid": "M3.8 3.8h6.6v6.6H3.8V3.8ZM13.6 3.8h6.6v6.6h-6.6V3.8ZM3.8 13.6h6.6v6.6H3.8v-6.6ZM13.6 13.6h6.6v6.6h-6.6v-6.6Z",
    "menu": "M3.8 6.4h16.4M3.8 12h16.4M3.8 17.6h16.4",
    "chevron-right": "M9.2 5.2 16 12l-6.8 6.8",
    "chevron-down": "M5.2 9.2 12 16l6.8-6.8",
    "arrow-up-right": "M6.8 17.2 17.2 6.8M8.8 6.8h8.4v8.4",
    "moon": "M20.2 14.6A8.8 8.8 0 0 1 9.4 3.8a8.8 8.8 0 1 0 10.8 10.8Z",
    "sun": "M12 16.6a4.6 4.6 0 1 0 0-9.2 4.6 4.6 0 0 0 0 9.2ZM12 2.2v2.2M12 19.6v2.2M2.2 12h2.2M19.6 12h2.2M5.1 5.1l1.6 1.6M17.3 17.3l1.6 1.6M5.1 18.9l1.6-1.6M17.3 6.7l1.6-1.6",
    "package": "M12 2.8 3.2 7.5v9l8.8 4.7 8.8-4.7v-9L12 2.8ZM3.2 7.5 12 12.2l8.8-4.7M12 12.2v9",
    "wallet": "M3.8 7.4A2.6 2.6 0 0 1 6.4 4.8h12.8v14.4H6.4a2.6 2.6 0 0 1-2.6-2.6V7.4ZM19.2 9.8h-4.2a2.2 2.2 0 0 0 0 4.4h4.2M15.4 12h.01",
    "megaphone": "M3.8 9.8v4.4h3.2l8.4 4.2V5.6L7 9.8H3.8ZM18.6 9.2a4.2 4.2 0 0 1 0 5.6M6.8 14.2l1.1 5.2h2.6l-1.1-5.2",
    "badge-check": "M12 2.8l2.5 1.8 3 .2.9 2.9 2.4 1.8-.9 2.9.9 2.9-2.4 1.8-.9 2.9-3 .2L12 21.2l-2.5-1.8-3-.2-.9-2.9-2.4-1.8.9-2.9-.9-2.9 2.4-1.8.9-2.9 3-.2L12 2.8ZM8.9 12.1l2.2 2.2 4.2-4.3",
    "dashboard": "M3.8 3.8h7v10.4h-7V3.8ZM3.8 16.4h7v3.8h-7v-3.8ZM13.2 3.8h7v3.8h-7V3.8ZM13.2 9.8h7v10.4h-7V9.8Z",
    "chevron-left": "M14.8 5.2 8 12l6.8 6.8",
    "chevron-up": "M5.2 14.8 12 8l6.8 6.8",
    "arrow-left": "M20.2 12H3.8M9.4 5.4 2.8 12l6.6 6.6",
    "arrow-right": "M3.8 12h16.4M14.6 5.4l6.6 6.6-6.6 6.6",
    "arrow-down": "M12 3.8v16.4M5.4 13.6l6.6 6.6 6.6-6.6",
    "refresh": "M20.2 5.8v5.4h-5.4M3.8 18.2v-5.4h5.4M3.8 12.8A8.4 8.4 0 0 1 18 7.4l2.2 3.8M20.2 11.2A8.4 8.4 0 0 1 6 16.6l-2.2-3.8",
    "save": "M4.8 3.8h11.4l3 3v13.4H4.8V3.8ZM8 3.8v5.4h7.6V3.8M8 20.2v-6h8v6",
    "copy": "M8.8 3.8h11.4v11.4H8.8V3.8ZM3.8 8.8h2v11.4h11.4v2H3.8V8.8Z",
    "folder": "M3.8 5.8h6.2l2 2.4h8.2v11.4H3.8V5.8Z",
    "folder-open": "M3.8 5.8h6.2l2 2.4h8.2v3.4M3.8 19.6 6.2 11.6h16.4l-2.4 8H3.8Z",
    "image": "M3.8 4.8h16.4v14.4H3.8V4.8ZM3.8 16.2l4.6-4.6 3.4 3.4 3.2-3.2 5.2 5.2M8.6 9.8h.01",
    "camera": "M4.2 7.8h3.4l1.6-2.4h5.6l1.6 2.4h3.4v11H4.2v-11ZM12 16.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4Z",
    "route": "M5.2 6.2a2 2 0 1 0 0-4 2 2 0 0 0 0 4ZM18.8 21.8a2 2 0 1 0 0-4 2 2 0 0 0 0 4ZM5.2 6.2v6.2c0 2 1.4 3.2 3.4 3.2h6.8c2 0 3.4 1.2 3.4 3.2v1",
    "flag": "M6.2 21.2V3.2M6.2 4.2h10.2l-1.8 3.6 1.8 3.6H6.2",
    "gauge": "M12 20.2a8.2 8.2 0 1 1 8.2-8.2M12 12l4.4-4.4M12 12h.01",
    "percent": "M6.2 6.2 17.8 17.8M7.2 8.2a1.8 1.8 0 1 0 0-3.6 1.8 1.8 0 0 0 0 3.6ZM16.8 19.4a1.8 1.8 0 1 0 0-3.6 1.8 1.8 0 0 0 0 3.6Z",
    "credit-card": "M2.8 5.8h18.4v12.4H2.8V5.8ZM2.8 9.8h18.4M6.2 14.6h4",
    "wifi": "M2.6 8.8a14.2 14.2 0 0 1 18.8 0M5.8 12.2a9.4 9.4 0 0 1 12.4 0M9 15.6a5 5 0 0 1 6 0M12 19h.01",
    "wifi-off": "M2.8 2.8l18.4 18.4M8.8 8.8a14 14 0 0 1 12.6 0M5.8 12.2a9.4 9.4 0 0 1 4.2-1.9M14 10.4a9.4 9.4 0 0 1 4.4 1.8M9 15.6a5 5 0 0 1 6 0M12 19h.01",
    "log-out": "M9.8 4.2H4.2v15.6h5.6M14.2 8.2 18 12l-3.8 3.8M9.8 12H21",
    "user-check": "M9.2 11.4a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6ZM3.2 20.2c.4-3.8 2.9-5.9 6-5.9 1.2 0 2.3.3 3.2.8M15.2 16.6l2 2 3.6-3.8",
    "user-plus": "M9.2 11.4a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6ZM3.2 20.2c.4-3.8 2.9-5.9 6-5.9 1.2 0 2.3.3 3.2.8M17.8 14.2v5.6M15 17h5.6",
    "file-text": "M5.8 2.8h8.4l5.4 5.4v13H5.8v-18.4ZM14.2 2.8v5.4h5.4M8.8 12h6.4M8.8 15.6h6.4M8.8 19.2h4",
    "inbox": "M3.2 12.8 5.4 4.2h13.2l2.2 8.6v6.4H3.2v-6.4ZM3.2 12.8h5l1.4 2.2h4.8l1.4-2.2h5",
    "mail": "M2.8 5.8h18.4v12.4H2.8V5.8ZM2.8 6.6 12 13.2l9.2-6.6",
    "phone-call": "M6.6 3.2 9.2 7.4 7.2 9.6c1.2 2.6 3.2 4.6 5.8 5.8l2.2-2 4.2 2.6-.6 3.2c-8.4 1.2-15.2-5.6-14-14l3.2-.6Z",
    "calendar-days": "M3.8 6.2h16.4V20.2H3.8V6.2ZM3.8 10.4h16.4M8 3.2v4.8M16 3.2v4.8M7.4 13.8h.01M11 13.8h.01M14.6 13.8h.01M7.4 17.2h.01M11 17.2h.01M14.6 17.2h.01",
    "clipboard-check": "M8.2 4.8H5.8v15.4h12.4V4.8h-2.4M8.2 4.8V3.2h7.6v1.6M8.2 4.8h7.6M9 12.6l2 2 3.8-4",
    "award": "M12 14.6a5 5 0 1 0 0-10 5 5 0 0 0 0 10ZM8.6 13.8 7.2 21.2 12 19l4.8 2.2-1.4-7.4",
    "trophy": "M7.8 3.8h8.4v4.6a4.2 4.2 0 0 1-8.4 0V3.8ZM7.8 5.2H4.2v1.6a3.2 3.2 0 0 0 3.2 3.2M16.2 5.2h3.6v1.6a3.2 3.2 0 0 1-3.2 3.2M12 12.6v4.2M8.2 20.2h7.6M9.8 16.8h4.4v3.4H9.8v-3.4Z",
    "barcode": "M4.2 5.8v12.4M7 5.8v12.4M9.8 5.8v12.4M13 5.8v12.4M16.6 5.8v12.4M19.8 5.8v12.4",
    "fingerprint": "M12 3.8a8.2 8.2 0 0 0-8.2 8.2M12 7a5 5 0 0 0-5 5v3.2M12 10.2a1.8 1.8 0 0 0-1.8 1.8v5.2M15 8.2a5 5 0 0 1 2 4v2M17.8 13.8v2.4M14.8 15.2v3.4M9.8 19.8v-1.4",
    "undo": "M8.8 5.2 4.2 9.8l4.6 4.6M4.2 9.8h9.6a5.6 5.6 0 0 1 0 11.2H8.6",
    "redo": "M15.2 5.2 19.8 9.8l-4.6 4.6M19.8 9.8h-9.6a5.6 5.6 0 0 0 0 11.2h5.2",
    "sliders": "M4.2 7h9.6M18.2 7h1.6M4.2 17h1.6M10.2 17h9.6M15.4 4.6v4.8M7 14.6v4.8",
    "list": "M8.2 6.4h12M8.2 12h12M8.2 17.6h12M4.2 6.4h.01M4.2 12h.01M4.2 17.6h.01",
    "maximize": "M8.8 3.8H3.8v5M15.2 3.8h5v5M20.2 15.2v5h-5M3.8 15.2v5h5",
    "minimize": "M3.8 8.8h5v-5M20.2 8.8h-5v-5M15.2 20.2v-5h5M8.8 20.2v-5h-5",
    "play": "M8.2 4.2 19.8 12 8.2 19.8V4.2Z",
    "pause": "M8.2 4.8v14.4M15.8 4.8v14.4",
    "shield-alert": "M12 2.8 4.4 5.9v5.7c0 4.7 3.1 8.3 7.6 9.9 4.5-1.6 7.6-5.2 7.6-9.9V5.9L12 2.8ZM12 8.2v4.6M12 16.4h.01",
    "heart": "M12 20.2s-8.2-4.9-8.2-10.8a4.6 4.6 0 0 1 8.2-2.7 4.6 4.6 0 0 1 8.2 2.7c0 5.9-8.2 10.8-8.2 10.8Z",
    "bed": "M2.8 20.2v-7.6a2.4 2.4 0 0 1 2.4-2.4h13.6a2.4 2.4 0 0 1 2.4 2.4v7.6M3.2 9.8V5.4a2 2 0 0 1 2-2h13.6a2 2 0 0 1 2 2v4.4M2.8 16.4h18.4M6.4 8.2h3.6M14 8.2h3.6",
    "utensils": "M6.2 2.8v7.4M8.8 2.8v7.4M7.5 2.8v18.4M15 2.8c-2 2-2.4 4.4-1.4 6.6h5.2c1-2.2.6-4.6-1.4-6.6H15ZM16.8 9.4v11.8",
    "warehouse": "M2.8 9.8 12 3.8l9.2 6v10.4H2.8V9.8ZM7.2 20.2v-6.4h9.6v6.4M7.2 16.8h9.6",
}


class IconBuildError(ValueError):
    """Raised when icon definitions are invalid or unsafe."""


def _validate_icons(icons: dict[str, str]) -> dict[str, str]:
    if not icons:
        raise IconBuildError("Icon map must not be empty")

    validated: dict[str, str] = {}
    seen_paths: dict[str, str] = {}
    for name, path_data in icons.items():
        if not isinstance(name, str) or not ICON_NAME_RE.match(name):
            raise IconBuildError(
                f"Invalid icon name '{name}'; expected kebab-case [a-z0-9-]"
            )
        if not isinstance(path_data, str) or not path_data.strip():
            raise IconBuildError(f"Icon '{name}' must have non-empty SVG path data")
        cleaned_path = path_data.strip()
        if any(ch in cleaned_path for ch in ("<", ">", '"')):
            raise IconBuildError(f"Icon '{name}' path contains unsafe XML characters")
        if not cleaned_path[0].isalpha() or cleaned_path[0] not in "Mm":
            raise IconBuildError(f"Icon '{name}' must start with a move command")
        duplicate = seen_paths.get(cleaned_path)
        if duplicate is not None:
            raise IconBuildError(f"Icons '{duplicate}' and '{name}' share the same path")
        seen_paths[cleaned_path] = name
        validated[name] = cleaned_path

    return dict(sorted(validated.items()))


def _shared_stroke_attrs() -> str:
    return (
        f'viewBox="0 0 {GRID_SIZE} {GRID_SIZE}" fill="none" '
        f'stroke="currentColor" stroke-width="{STROKE_WIDTH:g}" '
        f'stroke-linecap="round" stroke-linejoin="round"'
    )


def render_single_svg(path_data: str) -> str:
    attrs = _shared_stroke_attrs()
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" {attrs} '
        f'width="{GRID_SIZE}" height="{GRID_SIZE}" aria-hidden="true">'
        f'<path d="{path_data}"/></svg>\n'
    )


def render_sprite_svg(icons: dict[str, str]) -> str:
    attrs = _shared_stroke_attrs()
    lines = [
        '<svg xmlns="http://www.w3.org/2000/svg" style="display:none" aria-hidden="true">'
    ]
    for name, path_data in icons.items():
        lines.append(f'  <symbol id="i-{name}" {attrs}><path d="{path_data}"/></symbol>')
    lines.append("</svg>")
    return "\n".join(lines) + "\n"


def render_manifest_json(icons: dict[str, str]) -> str:
    payload = {
        "grid": GRID_SIZE,
        "stroke": STROKE_WIDTH,
        "count": len(icons),
        "icons": icons,
    }
    return json.dumps(payload, indent=2) + "\n"


def render_readme(icons: dict[str, str]) -> str:
    names = list(icons.keys())
    rows = [
        "# CampusCore icon set (generated)",
        "",
        f"{len(names)} outline icons on a {GRID_SIZE} px grid, "
        f"{STROKE_WIDTH:g} px stroke, round caps and joins, `currentColor`.",
        "Generated by `tools/build_icons.py`; do not edit by hand.",
        "",
        "## Files",
        "",
        "- `svg/<name>.svg` — one icon per file for design tools.",
        "- `sprite.svg` — every icon as `<symbol id=\"i-<name>\">` for the prototype.",
        "- `icons.json` — machine-readable paths for app code and tests.",
        "",
        "## Usage",
        "",
        "```html",
        '<svg class="ic"><use href="#i-home"/></svg>',
        "```",
        "",
        "## Names",
        "",
    ]
    rows.extend(f"- `{name}`" for name in names)
    return "\n".join(rows) + "\n"


def _prune_stale_svgs(svg_dir: Path, valid_names: set[str]) -> None:
    if not svg_dir.exists():
        return
    for existing in svg_dir.glob("*.svg"):
        if existing.stem not in valid_names:
            existing.unlink()


def render_contact_sheet(icons: dict[str, str]) -> str:
    cells = []
    for name, path_data in icons.items():
        large = (
            f'<svg viewBox="0 0 {GRID_SIZE} {GRID_SIZE}" width="44" height="44" '
            f'fill="none" stroke="#0B6B58" stroke-width="{STROKE_WIDTH:g}" '
            'stroke-linecap="round" stroke-linejoin="round">'
            f'<path d="{path_data}"/></svg>'
        )
        small = (
            f'<svg viewBox="0 0 {GRID_SIZE} {GRID_SIZE}" width="22" height="22" '
            f'fill="none" stroke="#202C28" stroke-width="{STROKE_WIDTH:g}" '
            'stroke-linecap="round" stroke-linejoin="round">'
            f'<path d="{path_data}"/></svg>'
        )
        cells.append(
            '<figure class="cell">'
            f'<div class="pair">{large}{small}</div>'
            f'<figcaption>{name}</figcaption>'
            '</figure>'
        )
    body = "\n".join(cells)
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>CampusCore icon contact sheet ({len(icons)} icons)</title>
<style>
  :root {{ color-scheme: light; }}
  * {{ box-sizing: border-box; }}
  body {{ margin: 0; padding: 32px 36px 44px; background: #F5F7F5;
    color: #202C28; font: 14px/1.4 Inter, "Segoe UI", system-ui, sans-serif; }}
  header {{ display: flex; align-items: baseline; gap: 16px; margin: 0 0 22px; }}
  h1 {{ margin: 0; font-size: 24px; letter-spacing: -0.4px; }}
  header p {{ margin: 0; color: #4B5C55; font-size: 13px; }}
  .grid {{ display: grid; grid-template-columns: repeat(6, 1fr); gap: 12px; }}
  .cell {{ margin: 0; padding: 14px 12px 10px; background: #fff; border: 1px solid #DCE4DF;
    border-radius: 10px; display: flex; flex-direction: column; align-items: center; gap: 10px; }}
  .pair {{ display: flex; align-items: center; gap: 12px; height: 44px; }}
  figcaption {{ font: 500 11px/1.3 "JetBrains Mono", ui-monospace, monospace;
    color: #4B5C55; word-break: break-all; text-align: center; }}
</style>
</head>
<body>
<header>
  <h1>CampusCore icons</h1>
  <p>{len(icons)} shapes &middot; {GRID_SIZE} px grid &middot; {STROKE_WIDTH:g} px stroke &middot; 44 px and 22 px</p>
</header>
<main class="grid">
{body}
</main>
</body>
</html>
"""


def _check_generated(out_dir: Path, icons: dict[str, str]) -> None:
    svg_dir = out_dir / "svg"
    stale: list[str] = []
    for name, path_data in icons.items():
        path = svg_dir / f"{name}.svg"
        if not path.exists() or path.read_text(encoding="utf-8") != render_single_svg(path_data):
            stale.append(f"svg/{name}.svg")
    if not stale:
        expected = {
            "sprite.svg": render_sprite_svg(icons),
            "icons.json": render_manifest_json(icons),
            "README.md": render_readme(icons),
            "contact-sheet.html": render_contact_sheet(icons),
        }
        for name, content in expected.items():
            path = out_dir / name
            if not path.exists() or path.read_text(encoding="utf-8") != content:
                stale.append(name)
        if svg_dir.exists():
            for existing in sorted(svg_dir.glob("*.svg")):
                if existing.stem not in icons:
                    stale.append(f"svg/{existing.name}")
    if stale:
        raise IconBuildError(
            "stale generated icons: " + ", ".join(stale) + " (run python tools/build_icons.py)"
        )


def build_icons(out_dir: Path, *, check_only: bool = False) -> int:
    icons = _validate_icons(ICONS)
    svg_dir = out_dir / "svg"
    sprite_path = out_dir / "sprite.svg"
    manifest_path = out_dir / "icons.json"
    readme_path = out_dir / "README.md"
    sheet_path = out_dir / "contact-sheet.html"

    if check_only:
        _check_generated(out_dir, icons)
        return len(icons)

    svg_dir.mkdir(parents=True, exist_ok=True)
    for name, path_data in icons.items():
        (svg_dir / f"{name}.svg").write_text(
            render_single_svg(path_data),
            encoding="utf-8",
        )

    _prune_stale_svgs(svg_dir, set(icons.keys()))
    sprite_path.write_text(render_sprite_svg(icons), encoding="utf-8")
    manifest_path.write_text(render_manifest_json(icons), encoding="utf-8")
    readme_path.write_text(render_readme(icons), encoding="utf-8")
    sheet_path.write_text(render_contact_sheet(icons), encoding="utf-8")
    return len(icons)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    default_out = Path(__file__).resolve().parents[1] / "design/icons"
    parser = argparse.ArgumentParser(description="Build CampusCore icon set artifacts.")
    parser.add_argument(
        "--out",
        type=Path,
        default=default_out,
        help="Output directory for svg/, sprite.svg, and icons.json.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Validate icon definitions without writing files.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        count = build_icons(args.out.resolve(), check_only=args.check)
    except (OSError, IconBuildError) as exc:
        print(f"ICON BUILD ERROR: {exc}", file=sys.stderr)
        return 1

    action = "validated" if args.check else "built"
    print(f"{count} icons {action}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
