# Carousel Skill 03 — Stock Photography & MIT rembg Transparent Cutouts

## 1. Zero AI Image Generation Mandate
- NEVER generate images with DALL-E, FLUX, Imagen, or Midjourney.
- Only use the real stock assets pre-fetched in `/workspace/assets/manifest.json` (sourced from Pexels, Pixabay, Openverse/Wikimedia, or the user's Trimqa Library) plus crisp inline SVG icons/charts.

## 2. Transparent Cutout & Smart Cropper Workflow
- When a layout places a person, product, pen, desk prop, or object over color blocks or graph paper (e.g., `business_colorblock_cutout`, `scrapbook_collage_panoramic`), run:
  `/usr/local/bin/carousel-cutout --input <raw_photo> --output <cutout.png> [--sticker-border]`
- `--sticker-border` adds a crisp white die-cut outline around transparent objects for scrapbook/collage stickers.
- Always position human cutouts using `object-fit: contain; object-position: bottom center;` with `class="cutout" data-cutout="true"` so heads and shoulders are never awkwardly sliced mid-forehead.
- For framed/rounded photos inside cards or collage windows, run `/usr/local/bin/carousel-crop --input <raw_photo> --output <cropped.png> --width 640 --height 480 --focus upper_third --radius 28` (`--focus`: `upper_third`, `center`, `top`, `bottom`, `left`, `right`) so photos never stretch (`object-fit: cover` distortion) or clip heads.
- Reference processed local images directly via `file:///workspace/assets/...` (NEVER broken external hotlinks).

## 3. Deduplication & Clean Attribution
- Never reuse the same stock `sourceId` across multiple slides in the same carousel deck.
- Preserve photographer/source credits in `manifest.json` so attribution metadata stays attached to the rendered session.
- If zero stock photos are needed (`useStockPhotos: false` or pure typographic template), rely on crisp HTML/CSS cards, SVGs, typography, and micro-diagrams.
