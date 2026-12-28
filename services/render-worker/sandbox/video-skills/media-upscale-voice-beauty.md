# Auto Upscale, Beauty, Volume Stabilization & Voice Clean

Inspects source quality, removes voice background noise via DeepFilterNet3, stabilizes low/loud volume to -14 LUFS human level, balances lighting/beauty, and upscales up to 1080p/2K QHD.

# Studio Upscale, Volume Stabilization, Beauty Grade & DeepFilterNet3 Voice Clarity
- Automatically runs `/usr/local/bin/enhance-media` when `instructions.enhanceMedia` (default `true`) or `instructions.stabilizeVolume` (default `true`) is enabled.
- Volume Stabilization inspects input LUFS loudness (`tooQuiet` < -17.5 LUFS, `tooLoud` > -11.5 LUFS, dynamic swings > 9 LRA) and normalizes speech cleanly to comfortable human listening level (**-14 LUFS / -1.5 dBTP**) using multi-pass linear `loudnorm`, `acompressor`, `dynaudnorm`, and `alimiter`.
- Before editing user clips or running Whisper transcription:
  - Inspect `/workspace/assets/ENHANCEMENT_REPORT.json` and `/workspace/assets/MANIFEST.json`.
  - Use **`enhancedPath`** (`public/enhanced_*.mp4` / `.wav` / `.png`) for Remotion `<OffthreadVideo>` and `/usr/local/bin/whisper-transcribe`, which already contain **DeepFilterNet3 48kHz voice noise cancellation**, human-level volume stabilization (-14 LUFS), compression cleanup (`hqdn3d`), gradient debanding (`deband`), adaptive exposure beauty (`eq`), and crisp `zscale` Lanczos + AMD `cas` upscaling.
- Avoid double-filtering enhanced tracks manually inside Remotion; `/usr/local/bin/render-final` applies final studio CAS polish, optional 2K upscale, and final volume stabilization cleanly.
