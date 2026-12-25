# Studio Upscale, Beauty Grade & DeepFilterNet3 Voice Clarity

- Automatically runs `/usr/local/bin/enhance-media` when `instructions.enhanceMedia` is enabled (default `true`; skipped when user toggles it OFF).
- Before editing user clips or running Whisper transcription:
  - Inspects `/workspace/assets/ENHANCEMENT_REPORT.json` and `/workspace/assets/MANIFEST.json`.
  - Uses **`enhancedPath`** (`public/enhanced_*.mp4` / `.wav` / `.png`) for Remotion `<OffthreadVideo>` and `/usr/local/bin/whisper-transcribe`, which already contain **DeepFilterNet3 48kHz voice noise cancellation**, broadcast vocal EQ/loudnorm (-14 LUFS), compression artifact cleanup (`hqdn3d`), gradient debanding (`deband`), adaptive exposure beauty (`eq`), and crisp `zscale` Lanczos + AMD `cas` upscaling up to `1080p` / `2K QHD`.
- Avoid double-filtering enhanced tracks manually inside Remotion; `/usr/local/bin/render-final` applies final studio CAS polish, optional 2K upscale, and EBU R128 loudness mastering cleanly.
