#!/usr/bin/env python3
"""Self-hosted transparent background removal + optional die-cut sticker border using MIT rembg."""

import argparse
import os
import sys
from pathlib import Path

from PIL import Image, ImageFilter, ImageOps
from rembg import new_session, remove


def add_sticker_border(img: Image.Image, border_px: int = 12) -> Image.Image:
    rgba = img.convert("RGBA")
    alpha = rgba.getchannel("A")
    # Crisp mask threshold prevents faint gray background halos from expanding into sticker boxes
    hard_mask = alpha.point(lambda p: 255 if p >= 115 else 0)
    rgba.putalpha(alpha.point(lambda p: 0 if p < 35 else p))
    dilated = hard_mask.filter(ImageFilter.MaxFilter(size=border_px * 2 + 1))
    white_outline = Image.new("RGBA", rgba.size, (255, 255, 255, 0))
    white_outline.paste((255, 255, 255, 255), mask=dilated)
    combined = Image.alpha_composite(white_outline, rgba)
    return combined


def main() -> int:
    parser = argparse.ArgumentParser(description="Create transparent PNG cutout via rembg")
    parser.add_argument("--input", required=True, help="Source image path")
    parser.add_argument("--output", required=True, help="Destination transparent PNG path")
    parser.add_argument("--model", default=os.environ.get("REMBG_MODEL", "u2netp"), help="rembg ONNX model (u2netp or isnet-general-use)")
    parser.add_argument("--sticker-border", action="store_true", help="Add white die-cut sticker edge around cutout")
    parser.add_argument("--max-dim", type=int, default=1400, help="Resize longest side before segmentation for predictable RAM usage")
    args = parser.parse_args()

    src_path = Path(args.input)
    out_path = Path(args.output)
    if not src_path.exists():
        print(f"Input not found: {src_path}", file=sys.stderr)
        return 2

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with Image.open(src_path) as im:
        im = ImageOps.exif_transpose(im).convert("RGBA")
        if max(im.size) > args.max_dim:
            im.thumbnail((args.max_dim, args.max_dim), Image.Resampling.LANCZOS)

        session = new_session(args.model)
        cut = remove(im, session=session)
        if not isinstance(cut, Image.Image):
            cut = Image.fromarray(cut)
        cut = cut.convert("RGBA")

        if args.sticker_border:
            cut = add_sticker_border(cut, border_px=10)

        # Tight alpha crop so cutouts position cleanly inside HTML containers
        bbox = cut.getchannel("A").getbbox()
        if bbox:
            cut = cut.crop(bbox)

        cut.save(out_path, format="PNG", optimize=True)

    print(f"Saved cutout -> {out_path} ({cut.size[0]}x{cut.size[1]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
