# Editorial Stock Photo & Openverse B-Roll Cards

Use Openverse CC0/CC-BY, Pexels & Pixabay photography + audio cleanly inside structured rounded UI proof cards.

# Editorial Stock Photo & Openverse B-Roll Cards
- First inspect `/workspace/assets/stock/STOCK_MANIFEST.json` and `/workspace/assets/stock/images/` pre-curated from Openverse, Pexels, and Pixabay.
- If more CC0/CC-BY imagery or ambient audio is needed mid-edit, run `/usr/local/bin/openverse-fetch --query "<topic>" --kind image --limit 3 --out-dir /workspace/project/public/stock`.
- NEVER dump full-screen raw stock slides without design structure: frame selected stock images inside crisp rounded `20px` cards (`objectFit: "cover"`), tinted top label pills (`STEP 01`), or subtle Ken Burns `scale(1.0 -> 1.07)` motion.
- Respect attribution metadata in `openverse_manifest.json` / `STOCK_MANIFEST.json` when `creditRequired: true`.
