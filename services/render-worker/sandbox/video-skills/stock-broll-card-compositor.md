---
slug: stock-broll-card-compositor
name: Editorial Stock Photo & B-Roll Cards
category: visuals_seo
tags: stock, pixabay, pexels, b-roll, cards, editorial
---

# Editorial Stock Photo & B-Roll Cards
- Inspect `/workspace/assets/stock/STOCK_MANIFEST.json` and `/workspace/assets/stock/images/`.
- NEVER dump full-screen raw stock slideships without design structure: frame selected stock images inside crisp rounded `20px` cards (`objectFit: "cover"`), tinted top label pills (`EMERGENCY`, `STEP 01`), or subtle Ken Burns `scale(1.0 -> 1.07)` motion.
- Only pull assets explicitly provided in `STOCK_MANIFEST.json`; include required attribution text unobtrusively when `creditRequired: true`.
