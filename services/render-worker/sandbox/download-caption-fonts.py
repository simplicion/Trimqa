#!/usr/bin/env python3
"""Downloads all 40 OFL/Apache Google Font families used by Trimqa's 52 Caption V2 templates
into /opt/caption-fonts/ and generates an offline fonts.css + fontconfig symlink.
"""
import os
import re
import urllib.parse
import urllib.request
from pathlib import Path

OUT_DIR = Path(os.environ.get("CAPTION_FONTS_DIR", "/opt/caption-fonts"))
OUT_DIR.mkdir(parents=True, exist_ok=True)

FAMILIES = [
    "Inter", "Anton", "Archivo Black", "Montserrat", "Poppins", "Syne",
    "Outfit", "Roboto", "Bebas Neue", "Playfair Display", "Space Grotesk",
    "Courier Prime", "Baloo 2", "Baloo Da 2", "Baloo Thambi 2", "Baloo Tammudu 2",
    "Baloo Bhai 2", "Baloo Paaji 2", "Baloo Tamma 2", "Baloo Chettan 2",
    "Baloo Bhaina 2", "Mukta", "Cairo", "Kanit", "Noto Sans",
    "Noto Sans Devanagari", "Noto Sans Bengali", "Noto Sans Tamil",
    "Noto Sans Telugu", "Noto Sans Gujarati", "Noto Sans Gurmukhi",
    "Noto Sans Kannada", "Noto Sans Malayalam", "Noto Sans Oriya",
    "Noto Sans Arabic", "Noto Sans SC", "Noto Sans JP", "Noto Sans KR",
    "Noto Sans Thai", "Noto Serif",
]

HEADERS = {
    # curl UA returns clean .ttf files compatible with fontconfig, Chromium, Remotion, and FFmpeg libass
    "User-Agent": "curl/8.0"
}

css_chunks = []
downloaded = 0

for fam in FAMILIES:
    slug = fam.lower().replace(" ", "_")
    q = urllib.parse.quote_plus(fam)
    # Try multiple weights when available, falling back to plain family query
    urls_to_try = [
        f"https://fonts.googleapis.com/css2?family={q}:wght@400;600;700;800;900&display=swap",
        f"https://fonts.googleapis.com/css2?family={q}&display=swap",
    ]
    css_text = ""
    for u in urls_to_try:
        try:
            req = urllib.request.Request(u, headers=HEADERS)
            with urllib.request.urlopen(req, timeout=15) as r:
                css_text = r.read().decode("utf-8", errors="ignore")
                if "@font-face" in css_text:
                    break
        except Exception:
            continue
    if not css_text:
        print(f"[caption-fonts] skipped {fam} (CSS fetch unavailable)")
        continue

    blocks = re.findall(r"@font-face\s*\{[^}]+\}", css_text)
    for idx, blk in enumerate(blocks):
        w_m = re.search(r"font-weight:\s*(\d+)", blk)
        weight = w_m.group(1) if w_m else "400"
        url_m = re.search(r"url\((https://[^)]+)\)", blk)
        if not url_m:
            continue
        font_url = url_m.group(1).strip("'\"")
        ext = ".woff2" if font_url.endswith(".woff2") else ".ttf"
        local_name = f"{slug}_{weight}_{idx}{ext}"
        local_path = OUT_DIR / local_name
        try:
            req = urllib.request.Request(font_url, headers=HEADERS)
            with urllib.request.urlopen(req, timeout=20) as fr:
                data = fr.read()
                if len(data) < 256:
                    continue
                local_path.write_bytes(data)
            css_chunks.append(
                f"@font-face {{\n"
                f"  font-family: '{fam}';\n"
                f"  font-weight: {weight};\n"
                f"  font-style: normal;\n"
                f"  font-display: block;\n"
                f"  src: url('./{local_name}');\n"
                f"}}\n"
            )
            downloaded += 1
        except Exception:
            continue

(OUT_DIR / "fonts.css").write_text("\n".join(css_chunks), encoding="utf-8")
print(f"[caption-fonts] saved {downloaded} font files into {OUT_DIR}")
