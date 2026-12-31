---
slug: reel-kinetic-captions
name: Whisper Word-Level Kinetic Captions
category: reel_engine
isBase: false
tags: whisper, captions, subtitles, ass, kinetic, caption-templates
---

# Whisper Word-Level Kinetic Captions & 52 Curated Caption V2 Templates
- Always run `/usr/local/bin/whisper-transcribe --audio <vo_wav_or_source_mp4> --out /workspace/project/captions.json` to get millisecond `words: [{ word, start, end }]` timestamps.
- Import `{ CaptionOverlay, resolveCaptionTemplate, CAPTION_TEMPLATES_52 }` from `./lib/CaptionOverlay` / `./lib/captionTemplates` for any of Trimqa’s 52 curated Caption V2 styles (IMPACT_BOLD, SPOTLIGHT_WORD, KEYWORD_POP, FOUNDER_PUNCH, MUMBAI_STUDIO, DECCAN_GLOW, BOLD_DESI, DESI_DEVANAGARI, SOUTHERN_BOLD, etc.) with semantic keyword emphasis and safe zones.
- Keep bottom margin cleanly above mobile chrome (`bottom >= 200px` on 1080x1920).
