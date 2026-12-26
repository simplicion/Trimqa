# Studio Upscale, Volume Stabilization, Beauty Grade & DeepFilterNet3 Voice Clarity

- Automatically runs `/usr/local/bin/enhance-media` when `instructions.enhanceMedia` (default `true`) or `instructions.stabilizeVolume` (default `true`) is enabled.
- Inspects source loudness (`tooQuiet` < -17.5 LUFS, `tooLoud` > -11.5 LUFS, dynamic swings > 9 LRA) and stabilizes volume cleanly to comfortable human listening level (**-14 LUFS / -1.5 dBTP**) via multi-pass linear `loudnorm`, `acompressor`, `dynaudnorm`, and `alimiter`.
- Before editing user clips or running Whisper transcription:
  - Inspects `/workspace/assets/ENHANCEMENT_REPORT.json` and `/workspace/assets/MANIFEST.json`.
  - Uses **`enhancedPath`** (`public/enhanced_*.mp4` / `.wav` / `.png`) for Remotion `<OffthreadVideo>` and `/usr/local/bin/whisper-transcribe`, which already contain **DeepFilterNet3 48kHz voice noise cancellation**, human-level volume stabilization (-14 LUFS), compression artifact cleanup (`hqdn3d`), gradient debanding (`deband`), adaptive exposure beauty (`eq`), and crisp `zscale` Lanczos + AMD `cas` upscaling up to `1080p` / `2K QHD`.
- Avoid double-filtering enhanced tracks manually inside Remotion; `/usr/local/bin/render-final` applies final studio CAS polish, optional 2K upscale, and final volume stabilization cleanly.
