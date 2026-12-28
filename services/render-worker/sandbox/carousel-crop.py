#!/usr/bin/env python3
"""Smart focal aspect-ratio cropper for stock photos and library visuals in carousels."""

import argparse
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps


FOCUS_ANCHORS = {
    "center": (0.5, 0.5),
    "top": (0.5, 0.12),
    "upper_third": (0.5, 0.28),
    "bottom": (0.5, 0.85),
    "left": (0.18, 0.5),
    "right": (0.82, 0.5),
}


def apply_rounded_corners(img: Image.Image, radius: int) -> Image.Image:
    if radius <= 0:
        return img
    rgba = img.convert("RGBA")
    mask = Image.new("L", rgba.size, 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle([(0, 0), rgba.size], radius=radius, fill=255)
    rgba.putalpha(mask)
    return rgba


def main() -> int:
    parser = argparse.ArgumentParser(description="Crop and fit an image cleanly for carousel slots")
    parser.add_argument("--input", required=True, help="Input image path")
    parser.add_argument("--output", required=True, help="Output cropped image path")
    parser.add_argument("--width", type=int, default=800, help="Target width in px")
    parser.add_argument("--height", type=int, default=800, help="Target height in px")
    parser.add_argument(
        "--focus",
        default="upper_third",
        choices=list(FOCUS_ANCHORS.keys()),
        help="Focal crop anchor (default upper_third preserves portraits/heads)",
    )
    parser.add_argument("--radius", type=int, default=0, help="Optional rounded corner radius in px (forces RGBA PNG)")
    args = parser.parse_args()

    src_path = Path(args.input)
    out_path = Path(args.output)
    if not src_path.exists():
        print(f"Input not found: {src_path}", file=sys.stderr)
        return 2

    target_w = max(64, int(args.width))
    target_h = max(64, int(args.height))
    anchor = FOCUS_ANCHORS.get(args.focus, (0.5, 0.28))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with Image.open(src_path) as im:
        im = ImageOps.exif_transpose(im)
        if im.mode not in ("RGB", "RGBA"):
            im = im.convert("RGBA" if out_path.suffix.lower() == ".png" or args.radius > 0 else "RGB")

        fitted = ImageOps.fit(
            im,
            (target_w, target_h),
            method=Image.Resampling.LANCZOS,
            centering=anchor,
        )

        if args.radius > 0:
            fitted = apply_rounded_corners(fitted, args.radius)
            if out_path.suffix.lower() != ".png":
                out_path = out_path.with_suffix(".png")
            fitted.save(out_path, format="PNG", optimize=True)
        elif out_path.suffix.lower() in (".jpg", ".jpeg"):
            fitted.convert("RGB").save(out_path, format="JPEG", quality=90, optimize=True)
        elif out_path.suffix.lower() == ".webp":
            fitted.save(out_path, format="WEBP", quality=90, method=6)
        else:
            fitted.save(out_path, format="PNG", optimize=True)

    print(f"Cropped image -> {out_path} ({target_w}x{target_h}, focus={args.focus})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
