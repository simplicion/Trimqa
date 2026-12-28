# Carousel Skill 02 — Layout Grammar, Visual Rhythm & Panoramic Bridges

Use this skill when generating HTML/CSS slide decks rendered at `1080x1350` (Instagram 4:5 portrait) or `1080x1080` (1:1 square) via headless Chromium.

## 1. Non-Negotiable Typography & Margins
- Perimeter safe padding: minimum `64px` top/sides, `72px` bottom (safe from mobile UI overlays & dots).
- Slide 1 display `<h1>`: `58px-76px`, line-height `1.04-1.12`, tight negative tracking (`-0.025em`).
- Value slide headings `<h2>`: `42px-54px`.
- Body text / bullet copy: `26px-32px` (never smaller than `22px` on a `1080x1350` canvas).
- Strict word budget: **<= 45 words total per value slide**. Prefer `12-28` words with breathing whitespace (`>= 28%` open canvas).

## 2. 60 / 30 / 10 Color Discipline & Contrast
- **60%** clean base surface (`#FFFFFF`, `#FAF8F5`, or deep slate `#0B0F19`), **30%** structural secondary containers/color blocks, **10%** single primary accent.
- Avoid muddy gradients behind body copy. Use crisp solid cards, color-block containers, subtle graph-paper grids, or clean dark scrims over full-bleed photography.

## 3. Slide-to-Slide Rhythm (Zero Repetition)
- Never render two consecutive slides with the exact same layout geometry.
- Alternate density: **Hero Cover -> Bullets/Benefits Card -> Split Cutout Photo -> Numbered Steps -> Panoramic or Chart/Comparison -> Clean CTA**.

## 4. Two High-Performing Flagship Geometries
- **Business Color-Block Cutout (`business_colorblock_cutout`)**: Crisp white card shell, bold primary + lime/emerald rounded containers, top mini-bar handle pill, bottom rounded domain/contact pill, subject PNG cutout cleanly anchored left, right, or center-bottom behind callout pills.
- **Scrapbook Collage Panoramic (`scrapbook_collage_panoramic`)**: Real photo background strip behind tilted graph-paper notebook sheets (`box-shadow`), binder clip/taped corners, handwritten font (`Caveat`) headings + sans-serif body bullets.
- **Cross-Slide Panoramic Bridge**: When `usePanoramic: true`, render adjacent slides (`i` and `i+1`) or a `2160x1350` wide canvas cut cleanly down `x = 1080px` so a rotated prop/cutout/pen spans seamlessly across the swipe seam!

## 5. Generative Template Rule (Reference != Static Copy)
- Treat any chosen template or attached reference images (`ref-01..ref-05`) ONLY as the visual grammar: canvas palette, typography weight/scale, card radii, border strokes, shadow elevation, and cutout/block geometry.
- **NEVER** copy static topic text, hardcoded business numbers, or off-topic icons/photos from a template or reference screenshot.
- **Always synthesize bespoke inline SVGs** (arrow pills, checklist badges, sparklines, domain icons) tailored cleanly to the user's specific topic (`2px` stroke rounded `lucide`-style geometric vectors or crisp dark pill badges).
- **Prompt-Only Expansion**: When no reference screenshots are attached, elevate the user's short prompt with unexpected editorial details — crisp KPI stat strips, comparison tables, subtle dot/grid textures, rotated sticky callouts, and alternating light/accent rhythms — going beyond literal phrasing.
