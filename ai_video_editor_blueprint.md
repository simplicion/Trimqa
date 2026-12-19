# AI Social Studio — Complete Video Director & Editor Architecture Blueprint

> [!NOTE]
> This specification documents the exact, end-to-end engineering and directorial workflow used to transform raw talking-head footage + a visual style reference video into a finished, platform-ready vertical reel ([RAHUL_META_ADS_REEL_FINAL.mp4](file:///c:/Users/saavi/Desktop/rahul%20vidat/Export/RAHUL_META_ADS_REEL_FINAL.mp4)). It is structured so an AI coding agent or engineering team can implement these exact modules inside an automated **Social Studio** video editing application.

---

## 1. High-Level System Architecture

Rather than using fragile timeline-guessing or slow CSS real-time screen capture, the system separates **Understanding & Direction** (AI decision-making into a strict JSON schema) from **Deterministic Execution** (Python + FFmpeg + OpenCV/PIL + Headless Chromium `window.renderAt(t)`).

```mermaid
flowchart TD
    A["Inputs: Raw Video + Reference Video + User Prompt"] --> B["Stage 1: Probe & Audio/Style Extraction (ffprobe / ffmpeg)"]
    B --> C["Stage 2A: Multimodal Reference Deconstruction (StyleSpec)"]
    B --> D["Stage 2B: Word-Level ASR Transcription (faster-whisper-large-v3-turbo)"]
    B --> E["Stage 3: Silence Detection & Tight Cut Manifest (cut_manifest.json)"]
    E --> F["Stage 4: Lip-Synced Frame Enhancement (crop, grade, portrait bokeh)"]
    C --> G["Stage 5: AI Director Layer (SCENES + CAPTION_PHRASES + SFX_CUES)"]
    D --> G
    E --> G
    G --> H["Stage 6: Procedural Beat, SFX & Sidechain Audio Master (master_audio.wav)"]
    G --> I["Stage 7: Preview QA Grid (16 timestamps -> 4x4 sheet -> Visual Check)"]
    I -->|"Fix overlap / framing"| G
    I -->|"Approved"| J["Stage 8: Deterministic Chromium Frame Pipe -> FFmpeg H.264/AAC MP4"]
```

### Core Toolchain Stack
| Layer | Tool / Library | Purpose |
| :--- | :--- | :--- |
| **Media Inspection & Remux** | `ffprobe`, `ffmpeg` | Stream probing, `.mov` → `.mp4` remux (`-c copy`), frame extraction, silence detection |
| **Speech-to-Text (Word Sync)** | `faster-whisper` (`large-v3-turbo`, `int8` CPU) | Word-level timestamps (`word_timestamps=True`) for active-word caption highlighting & beat triggers |
| **Audio Mastering & Ducking** | Python `wave`/`struct`/`math` + `ffmpeg` | Broadcast vocal EQ/compression, procedural lo-fi beat & SFX synthesis, `sidechaincompress`, `loudnorm` |
| **Frame Enhancement & Bokeh** | `opencv-python`, `numpy`, `Pillow`, `u2net` cutouts | Bicubic upscaling, warm creator LUT, unsharp masking, portrait depth-of-field bokeh, headroom crop |
| **Motion Graphics & Captions** | HTML5 + CSS3 + SVG + JS (`window.renderAt(t)`) | Frame-accurate glassmorphism cards, cream editorial slides, split-screens, word-pill captions |
| **Deterministic Video Encoder** | `playwright` (Chrome/Edge) + `ffmpeg` (`image2pipe`) | Captures every exact frame `t = i / fps` as JPEG and pipes directly into `libx264` + `aac` `+faststart` |

---

## 2. Stage 1: Media Ingestion, Probing & Style Telemetry

Every job begins by inspecting both the **raw source video** and the **reference video** with `ffprobe` and `ffmpeg`.

### 2.1 Stream Probing & Container Normalization
- Extract width, height, frame rate, duration, codec, and audio sample rate:
  ```powershell
  ffprobe -v error -show_format -show_streams input.mov
  ```
- If the uploaded container is `.mov` (or non-standard for browser/preview playback) and already H.264/AAC, remux losslessly in `<100ms`:
  ```powershell
  ffmpeg -y -i input.mov -c copy input.mp4
  ```
- Extract raw audio to `48kHz` stereo PCM WAV (`raw_audio.wav`) and extract raw video frames at target FPS (`24 fps`) into `raw_24fps/r_%04d.jpg` so frame lookups are `O(1)` random-access without FFmpeg seek drift.

### 2.2 Automated Style Signal Telemetry (`engine/style_analyzer.py`)
In [style_analyzer.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/engine/style_analyzer.py), FFmpeg extracts quantitative signals from the reference video:
- **Aspect ratio preset inference**: `width / height < 0.8` → `reels_9x16` (`1080×1920`).
- **Luminance & saturation baseline** (`fps=2,scale=320:-2,signalstats,metadata=mode=print`): extracts `YAVG` and `SATAVG` to compute gentle brightness/contrast/saturation targets.
- **Shot cadence** (`select='gt(scene,0.35)',showinfo`): estimates average seconds per visual change (`avg_shot_sec`).

---

## 3. Stage 2: Multimodal Understanding (How the AI "Understands" Both Videos)

An AI editor must understand **two orthogonal dimensions**: *how the reference feels and looks* (`StyleSpec`), and *what the speaker says and how they are framed* (`ContentSpec`).

### 3.1 Deconstructing the Reference Video (`StyleSpec`)
By sampling frames (`0.5–2.0 FPS`) and listening to the audio track of the reference video, the AI extracts a structured style profile rather than copying raw pixels:

| Visual / Audio Dimension | Extracted Rule from Reference Video |
| :--- | :--- |
| **Canvas Palette** | Warm cream `#FBF7F2` with soft ambient peach/orange radial glows (`rgba(232, 106, 51, 0.22)`), primary ink `#1C1917`, terracotta orange accent `#E86A33`. |
| **Talking-Head Aesthetic** | Bright, warm indoor lighting; chest-up framing; subtle zoom punches (`1.00 → 1.07` or `1.10 → 1.02`) on clause boundaries; clean natural background (no dark horror cutouts). |
| **Overlay UI Geometry** | Frosted-glass cards/pills (`backdrop-filter: blur(22px)`, `rgba(255, 252, 248, 0.78)`, `1.5px solid rgba(255,255,255,0.88)`, `border-radius: 28px`) and numbered circular badges (`01`, `02`, `03`). |
| **Split-Screen Pattern** | Top ~`41%` (`780px`) animated UI/demo panel over bottom `~59%` talking head, divided by a glowing curved SVG wave (`#E86A33 → #FFFFFF → #9333EA`). |
| **Caption System** | Short `2–4` word phrases at bottom safe zone (`bottom: 170px`). Active spoken word wrapped in a **forest-teal pill (`#176B53`)** with white text; inactive words switch polarity automatically (`#FFFBF6` + shadow on camera, `#1C1917` on light cream slides). |
| **Audio & SFX Signature** | Light upbeat Rhodes lo-fi groove (`~102 BPM`), crisp bubble `pop` on card entry, mechanical `click` on list ticks/typing, airy `whoosh` on scene switches, `snap` on zoom punches, and `chime` on outro CTA. |

### 3.2 Word-Level Transcription (`transcribe_turbo.py`)
In [transcribe_turbo.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/work/new_reel/transcribe_turbo.py), we feed `16kHz` mono `f32le` PCM extracted from the *cut* clean voice track (`clean_voice.wav`) directly into `faster-whisper-large-v3-turbo` with `word_timestamps=True`:

```python
pcm = subprocess.check_output([
    "ffmpeg", "-v", "error", "-i", clean_voice_wav,
    "-f", "f32le", "-acodec", "pcm_f32le", "-ac", "1", "-ar", "16000", "-"
])
audio = np.frombuffer(pcm, dtype=np.float32)
segs, _ = model.transcribe(audio, language="hi", word_timestamps=True)
```

> [!IMPORTANT]
> **Critical Lesson for Hinglish / Multilingual Reels:** Always run word-level ASR **after** silence trimming (`clean_voice.wav`), not only on the raw video, so every word timestamp `w.start` and `w.end` matches the final timeline to within `±10ms`. Then normalize raw ASR Devanagari/phonetic output into clean Romanized Hinglish (`"रेजक्ट" → "reject"`, `"लाइनिंग पीज" → "Landing Page"`) while preserving exact `[start, end]` timestamps.

---

## 4. Stage 3: Tight Rhythm Cutting & Voice Sync (`cut_manifest.json`)

Raw creator recordings contain dead air, breaths, and mid-sentence hesitations (`67.05s` raw → `55.78s` active speech).

### 4.1 Silence Detection & Keep-Segment Inversion
In [silence.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/engine/silence.py) and [build_cuts_and_audio.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/work/meta_ads_fix/build_cuts_and_audio.py):
1. Detect silences using FFmpeg: `silencedetect=noise=-32dB:d=0.22`.
2. Invert silence intervals into **keep segments** with asymmetric natural padding (`PAD_BEFORE = 0.045s`, `PAD_AFTER = 0.065s`) and merge segments separated by `< 0.04s`.
3. Place keep segments sequentially onto the destination timeline starting at `out_cursor = 0.18s` with a tight cadence gap `GAP = 0.055s` between clauses.

### 4.2 Broadcast Vocal Processing Per Segment
Each segment is extracted and processed independently with edge fades so jump cuts never click or pop:
```text
afade=t=in:ss=0:d=0.016,
afade=t=out:st={dur-0.02}:d=0.020,
highpass=f=85,
afftdn=nf=-24,
equalizer=f=180:t=q:w=1.0:g=1.6,
equalizer=f=3200:t=q:w=1.2:g=2.3,
equalizer=f=8500:t=q:w=1.0:g=1.2,
acompressor=threshold=-18dB:ratio=2.6:attack=8:release=110:makeup=2,
aresample=48000,aformat=channel_layouts=stereo
```
Segments are assembled via FFmpeg `adelay` + `amix` into `clean_voice.wav`, and every segment mapping is persisted in [cut_manifest.json](file:///c:/Users/saavi/Desktop/rahul%20vidat/work/meta_ads_fix/cut_manifest.json):
```json
{
  "idx": 1,
  "src_start": 0.53,
  "src_end": 2.68,
  "dst_start": 0.18,
  "dst_end": 2.33,
  "duration": 2.15
}
```

---

## 5. Stage 4: Frame-Exact Lip Sync & Visual Enhancement (`prepare_talking_head.py`)

To guarantee **zero audio-video lip drift** across cuts, every rendered destination frame index `f_idx` (`t_dst = f_idx / 24.0`) looks up its exact source frame via `map_dst_to_src()` in [prepare_talking_head.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/work/new_reel/prepare_talking_head.py):

```python
def map_dst_to_src(t_dst: float, segs: list[dict]) -> float:
    for s in segs:
        if s["dst_start"] <= t_dst <= s["dst_end"]:
            return s["src_start"] + (t_dst - s["dst_start"])
    # In 55ms inter-clause gaps: clamp to nearest segment edge
    ...
```

### 5.1 Automated Subject Framing & Portrait Bokeh Pipeline
Raw mobile/webcam footage often has excessive headroom or distracting ceiling fixtures (e.g., a ceiling fan medallion). Each unique `src_idx` frame goes through a 5-step enhancement:
1. **Bicubic Upscale (`478×850` → `720×1280`)** + **Unsharp Detail** (`addWeighted(graded, 1.30, blur, -0.30, 0)`).
2. **Warm Creator Color Grade**: slight shadow lift (`+0.025`), gentle contrast (`1.07`), warm red/green channel lift (`1.035` / `1.010`), blue tame (`0.955`).
3. **Background Bokeh + Ceiling Taming**: apply `GaussianBlur(sigma=11.0)` to the background, and smoothly blend a warm beige studio wall tone (`RGB 236, 223, 204`) with a soft golden top-left lamp radial glow over the upper ceiling zone (`y = 390..630`).
4. **Zero-Halo Soft Alpha Composite**: blend sharp foreground over blurred background using a heavily feathered (`13×13, sigma=4.0`) foreground segmentation mask (with a soft elliptical head/torso fallback mask when a precomputed cutout is absent). Because the background shares the room's natural colors, feathering eliminates cutout halos.
5. **Subject-Aware Crop**: crop `y=310..1280, x=88..634` (`546×970` → `720×1280`), completely removing the ceiling fixture while placing the speaker's eyes and shoulders in ideal creator proportions.

---

## 6. Stage 5: The AI Director Layer (What Goes Where & Why)

This is the core **Creative Director brain** your Social Studio app's AI prompt should implement. Given the transcript + `StyleSpec`, the Director segments the timeline into a visual rhythm where **no scene stays static for more than ~3–6 seconds**, alternating across 4 visual archetypes:

### 6.1 Scene Selection Decision Matrix

| Speech Function | Scene Archetype (`mode`) | Visual Behavior | Sync Rule |
| :--- | :--- | :--- | :--- |
| **01. Hook (`0.00–2.30s`)** | `talking_badge` | Full-screen talking head, smooth zoom `1.00 → 1.07`, floating icon card (`AD REJECTED`) pops at chest level (`top: 1325px`) | Icon pops on key noun (`"Meta"` / `"ad"`) |
| **02. Story / Pain (`2.30–6.13s`)** | `cream_rejected_grid` | Full-screen `#FBF7F2` cream slide; 4 Ad Manager rows pop sequentially and zoom onto highlighted row | Each row `delay` synced to clause rhythm; caption switches to `theme: "light"` |
| **03. Solution Roadmap (`6.13–11.43s`)** | `talking_roadmap` | Talking head + frosted `2-Step Solution` glass card (`01 Creative`, `02 Landing Page`), swapping to `Only Focus: Kaam Pe` pill | Card appears on `"solution"`, swaps on `"focus"` |
| **04. Cause / Proof (`11.43–18.02s`)** | `split_demo` (`policy_scan`) | Top `780px` cream UI (`AI Policy Scan` bar + 3 flagged items) + glowing wavy SVG divider + bottom talking head | Checklist items pop at exact timestamps (`1.9s, 2.9s, 4.1s` into scene) |
| **05. Lists / Categories (`20.85–29.25s`)** | `cream_dilemma` → `cream_niches` | Editorial filter diagram followed by 3 numbered cards (`01 Adult`, `02 Gaming`, `03 Stock Market`) | Card `t0` triggers directly on spoken word (`24.20s`, `25.00s`, `26.30s`) |
| **06. Energy Pivot (`32.44–40.05s`)** | `talking_metrics` | Snap zoom (`1.04 → 1.10`) on `"Nahi, bilkul nahi!"`, then 2×2 frosted metric pills (`Ads Run`, `Sales`, `Leads`, `Growth`) | Each pill triggers at exact word start (`35.16, 36.85, 37.90, 38.78`) |
| **07. Numbered Steps (`40.05–53.40s`)** | `talking_step_card` + `split_demo` | Frosted `01 The Creative` card → Split-screen `Smart Creative Strategy` checklist → `02 Landing Page` card | Step badges sit at `top: 1310px` (chest zone) |
| **08. CTA & Outro (`53.40–57.60s`)** | `talking_cta` → `outro_card` | Frosted search/comment bar typing `"PART 2"` letter-by-letter → full-screen Cream End Card with circular portrait + CTA pill | Typing characters synced to `click` SFX; End Card triggers `chime` SFX |

### 6.2 Safe-Zone Layout Rules (Zero Face Occlusion)
> [!CAUTION]
> **Critical Visual QA Rule:** In a `1080×1920` talking-head frame where the speaker's eyes sit around `y ≈ 750px` and mouth/chin around `y ≈ 950–1250px`:
> - **Never** place floating glass cards in `y = 650..1260px` on full-screen camera shots.
> - **Chest Overlay Zone:** `top: 1285px..1420px` (cleanly below the chin, above captions).
> - **Caption Safe Zone:** `bottom: 170px` (`y ≈ 1630..1750px`), safely above Instagram/TikTok/Shorts bottom UI chrome.
> - **Split-Screen Geometry:** Top demo `height: 780px`, SVG wave at `top: 718px`, bottom talking head starting at `top: 745px` with image shifted `margin-top: -310px` so the speaker's full head sits cleanly between `y = 830px` and `y = 1520px`, leaving captions over the dark shirt below the beard.

---

## 7. Stage 6: Procedural Beat, SFX & Audio Mastering (`build_audio_v2.py`)

Instead of relying on external copyrighted MP3s, [build_audio_v2.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/work/new_reel/build_audio_v2.py) synthesizes a deterministic `48kHz` stereo music bed and 5 UI/motion SFX directly in Python, then mixes them with FFmpeg.

### 7.1 Music Bed & Synthesized SFX Library
- **Creator Lo-Fi Bed (`102 BPM`)**: Warm Rhodes-style electric piano (`Fmaj7 → G6 → Em7 → Am7` with fast attack + exponential bell decay), sub-bass root pulse, tight kick (beat 1 & 3), soft rim/snap (beat 2 & 4), light 8th-note shaker, and a `+45%` outro swell after `55.6s`.
- **5 Precision SFX Types**:
  1. `sfx_pop.wav` (`0.11s`): Upward pitch sweep `260Hz → 800Hz` — triggered whenever a floating pill, badge, or card pops in (`POP_TIMES`).
  2. `sfx_click.wav` (`0.045s`): Filtered noise + `1450Hz` transient — triggered on checklist rows ticking in and each letter typed in `"PART 2"` (`CLICK_TIMES`).
  3. `sfx_whoosh.wav` (`0.22s`): Low-passed noise sweep + `90→55Hz` sub — triggered on split-screen opens/closes and canvas transitions (`WHOOSH_TIMES`).
  4. `sfx_snap.wav` (`0.14s`): Punchy sub-drop + high-frequency transient — triggered on hook start and snap-zoom cuts (`SNAP_TIMES`).
  5. `sfx_chime.wav` (`0.55s`): Two-note harmonic pluck (`C5 523.25Hz` → `E5 659.25Hz`) — triggered on the final CTA end card (`CHIME_TIMES`).

### 7.2 Sidechain Ducking & Loudness Mastering
FFmpeg splits the clean voice (`asplit=2`) so it drives `sidechaincompress` on the low-passed music bed (`threshold=0.018`, `ratio=3.6`, `attack=20ms`, `release=320ms`), mixes all SFX at their exact `adelay` millisecond offsets, and normalizes the final output to streaming standards:
```text
loudnorm=I=-14.0:TP=-1.5:LRA=9.0
```

---

## 8. Stage 7 & 8: Deterministic Chromium Renderer & QA Loop

### 8.1 Why `window.renderAt(t)` Beats Real-Time Recording
In [meta_ads_ref2_template.html](file:///c:/Users/saavi/Desktop/rahul%20vidat/projects/meta_ads_ref2_template.html) and [reel_renderer.py](file:///c:/Users/saavi/Desktop/rahul%20vidat/engine/reel_renderer.py), **nothing uses CSS `@keyframes` or `requestAnimationFrame`**. Every single visual property (`scale`, `opacity`, `translateY`, typing character count, scan bar position, active caption pill) is a **pure mathematical function of `t`** driven by `clamp`, `lerp`, `easeOutCubic`, and `easeOutBack`:

```javascript
window.renderAt = function(t) {
  let active = DATA.scenes[DATA.scenes.length - 1];
  for (const s of DATA.scenes) {
    if (t >= s.start && t < s.end) { active = s; break; }
  }
  document.getElementById("sceneLayer").innerHTML = renderScene(active, t);
  renderCaptions(t);
  // Flash pulse on punchy transitions
  ...
};
```

Because `render_reel_mp4()` steps `frame_idx` from `0` to `round(total_sec * 24)`, evaluates `window.renderAt(t)`, captures `page.screenshot(type="jpeg", quality=95)`, and writes directly to FFmpeg's `stdin` (`-f image2pipe -vcodec mjpeg -r 24 -i - -i master_audio.wav -c:v libx264 -crf 18 -pix_fmt yuv420p -c:a aac -b:a 192k -movflags +faststart -shortest`), **audio-video synchronization is mathematically guaranteed** (`0ms` drift).

### 8.2 Mandatory Preview QA Step Before Full Render
Before spending ~2 minutes rendering all `1,382` frames:
1. Run `render_meta_ads_ref2.py --previews` (`~13s`) to capture 16 representative timestamps across every scene mode.
2. Stitch them into a `4×4` contact sheet (`preview_grid.jpg`).
3. Inspect visually with a vision model specifically checking:
   - Do any glass cards overlap eyes, nose, or mouth?
   - Does the split-screen wave sit cleanly above the speaker's head?
   - Do caption pills have high contrast on both light cream and dark camera scenes?
   - Are any background artifacts (e.g., ceiling fan hook) visible?
4. Patch HTML/CSS coordinates, re-run `--previews`, re-verify, and only then run `--render`.

---

## 9. Automating This in Your "Social Studio" App (Agent Contract)

To turn any user prompt + raw video + reference video into an automatic edit in your Social Studio app, structure your app's AI pipeline around this exact **JSON Director Contract** (`DirectorPlan`):

```json
{
  "meta": {
    "preset": "reels_9x16",
    "fps": 24,
    "total_duration_sec": 57.60
  },
  "style_tokens": {
    "canvas_bg": "#FBF7F2",
    "accent_primary": "#E86A33",
    "caption_pill_bg": "#176B53",
    "caption_dark_text": "#1C1917",
    "caption_light_text": "#FFFBF6",
    "music_bpm": 102,
    "music_mood": "upbeat_lofi_rhodes"
  },
  "talking_head_processing": {
    "silence_threshold_db": -32.0,
    "min_silence_sec": 0.22,
    "clause_gap_sec": 0.055,
    "portrait_bokeh": true,
    "headroom_crop_ratio": 0.24,
    "warm_grade": true
  },
  "scenes": [
    {
      "id": "hook_talking",
      "mode": "talking_badge | cream_rejected_grid | talking_roadmap | split_demo | cream_dilemma | cream_niches | talking_metrics | talking_step_card | talking_cta | outro_card",
      "start": 0.00,
      "end": 2.30,
      "zoom": [1.00, 1.07],
      "props": {
        "badge_label": "AD REJECTED",
        "overlay_top_px": 1325
      }
    }
  ],
  "captions": [
    {
      "start": 0.00,
      "end": 1.18,
      "theme": "dark | light",
      "words": [[0.00, 0.36, "Kya"], [0.36, 0.62, "Meta"]]
    }
  ],
  "sfx_cues": [
    { "time": 0.35, "type": "pop", "volume": 0.48 },
    { "time": 2.30, "type": "whoosh", "volume": 0.42 },
    { "time": 55.85, "type": "chime", "volume": 0.55 }
  ]
}
```

### Recommended Execution Flow for Your App's AI Agent
1. **Analyzer Agent (Vision + Whisper)**: Takes `raw_video` + `ref_video` → produces `StyleSpec` + `cut_manifest.json` + `word_timestamps.json`.
2. **Director LLM**: Takes `StyleSpec` + `word_timestamps.json` + `user_prompt` → outputs the single `DirectorPlan` JSON above (choosing scene templates, safe-zone coordinates, text highlights, and exact SFX cue timestamps).
3. **Deterministic Worker (Non-LLM)**:
   - Runs `prepare_talking_head` (FFmpeg + OpenCV/PIL) using `cut_manifest.json`.
   - Runs `build_audio` (procedural bed + SFX + FFmpeg `sidechaincompress` + `loudnorm`).
   - Runs `render_preview_frames` → feeds contact sheet to Vision QA check (1-iteration auto-fix if overlap detected).
   - Runs `render_reel_mp4` → outputs final `.mp4` ready for the user to download or publish.
