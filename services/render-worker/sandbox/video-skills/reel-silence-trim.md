---
slug: reel-silence-trim
name: Auto-Editor Silence Trim & Jump-Cut Manifest
category: reel_engine
isBase: false
tags: auto-editor, silence, jump-cut, retention, ffmpeg
---

# Auto-Editor Silence Trim & Jump-Cut Manifest
- On uploaded talking-head clips or screen recordings with pauses, run `/usr/local/bin/auto-editor <input.mp4> --margin 0.1s --edit audio:threshold=4% -o /workspace/project/public/trimmed_cut.mp4` before transcription/rendering.
- Fallback cleanly to FFmpeg `silencedetect` (`-35dB, >0.45s`) with 80-120ms breathing edges if a stream has custom multi-track constraints.
- Align visual beat transitions tightly with each cut point.
