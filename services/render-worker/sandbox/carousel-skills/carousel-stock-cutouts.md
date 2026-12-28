# Carousel Skill 03 — Stock Photography & MIT rembg Transparent Cutouts

## 1. Zero AI Image Generation Mandate
- NEVER generate images with DALL-E, FLUX, Imagen, or Midjourney.
- Only use the real stock assets pre-fetched in `/workspace/assets/manifest.json` (sourced from Pexels, Pixabay, Openverse/Wikimedia, or the user's Trimqa Library) plus crisp inline SVG icons/charts.

## 2. Transparent Cutout Workflow (`carousel-cutout`)
- When a layout places a person, product, pen, desk prop, or object over color blocks or graph paper (e.g., `business_colorblock_cutout`, `scrapbook_collage_panoramic`), run:
  `/usr/local/bin/carousel-cutout --input <raw_photo> --output <cutout.png> [--sticker-border]`
- `--sticker-border` adds a crisp white die-cut outline around transparent objects for scrapbook/collage stickers.
- Always position human cutouts using `object-fit: contain; object-position: bottom center;` so heads and shoulders are never awkwardly sliced mid-forehead.

## 3. Deduplication & Clean Attribution
- Never reuse the same stock `sourceId` across multiple slides in the same carousel deck.
- Preserve photographer/source credits in `manifest.json` so attribution metadata stays attached to the rendered session.
- If zero stock photos are needed (`useStockPhotos: false` or pure typographic template), rely on crisp HTML/CSS cards, SVGs, typography, and micro-diagrams.
