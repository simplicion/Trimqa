---
slug: reel-kinetic-captions
name: Whisper Word-Level Kinetic Captions
category: reel_engine
isBase: false
tags: whisper, captions, subtitles, ass, kinetic
---

# Whisper Word-Level Kinetic Captions
- Always run `/usr/local/bin/whisper-transcribe --audio <vo_wav_or_source_mp4> --out /workspace/project/captions.json` to get millisecond `words: [{ word, start, end }]` timestamps.
- Render crisp, uncluttered captions (3-4 words per chunk) highlighting only the active spoken word using the scene single accent color.
- Keep bottom margin cleanly above mobile chrome (`bottom >= 200px` on 1080x1920).
