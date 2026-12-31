---
slug: reel-caption-sync-engine
name: Reel Caption Sync Engine
category: reel_engine
isBase: false
tags: captions, whisper, sync, reels, typography
---

# Reel Caption Sync Engine
- Always align screen text & highlighted word captions directly to `/workspace/project/captions.json` (`words: [{ word, start, end }]`) using `frame / fps` so spoken emphasis hits cleanly on frame.
- Display concise 2-to-4 word chunks inside safe zones (`bottom >= 200px` on 9:16), max 2 lines, high-contrast shadow/scrim, and honor spoken-vs-screen language split when requested.
- Never overlap captions on top of charts, speaker faces, or lower-third CTA pills.
