import type { StylePlaybook } from "./types";

export const FAST_HYPE: StylePlaybook = {
  id: "fast_hype",
  version: "1.0.0",
  label: "fast and punchy",
  matches: /\b(punch(y|ier)|hype|fast|energetic|high[- ]energy|viral|mr\.? ?beast|hormozi|tiktok|snappy|aggressive|exciting)\b/i,
  targets: {
    maxStaticSec: 3,
    cutsPerMin: [8, 30],
    zoomsPerMin: [2, 6],
    zoomScale: [1.15, 1.45],
    captionTemplate: "SPOTLIGHT_WORD",
    captionTemplatesOk: ["SPOTLIGHT_WORD", "IMPACT_BOLD", "PODCAST_DUO", "WORD_BOX_SLIDE", "BOLD_DESI"],
    brollPerMin: [2, 8],
    brollMaxShare: 0.4,
    musicDb: [-24, -16],
    sfxPerMin: [3, 12],
    pauseCutSec: 0.35,
  },
  craft: [
    "Something changes on screen at least every 3 s: a cut, a punch-in, B-roll, a title or a sticker.",
    "Hook in the first 1.5 s: open on the strongest line with a bold title and a punch-in.",
    "Breath-aware cuts: cut pauses over 0.35 s and fillers with 60–90 ms head / 100–140 ms tail padding + 40 ms crossfades so consonants never clip; keep 0.45–0.7 s dramatic silence right before a major reveal or number.",
    "Retake check: when a 3+ word opening phrase repeats within 12 s, keep only the cleaner later take.",
    "Word-by-word captions with semantic highlight (money green, warning red, key word accent); uppercase.",
    "Eye-line multicam zooms (1.15–1.45×) locked onto the tracked face box; alternate wide (1.0×) → medium → punch and never stack two zooms < 3 s apart.",
    "B-roll J/L-cuts: enter 150–300 ms before the spoken noun, hold 1.8–3.2 s, never cover peak facial reactions; apply gentle Ken Burns push (1.00→1.06) on still photos.",
    "Sound design: subtle riser → 250 ms -18 dB music drop before punchlines → varied organic whoosh/pop SFX (-14 to -22 dB).",
  ],
  examples: [
    {
      input: "40 s talking head, 9:16, 'make it punchy'",
      ops: "removeSilences(0.35) + cleanFillers; autoCaptions(template SPOTLIGHT_WORD, highlight #FFE600, uppercase); addText hook title 0-2 s; addZoom ×3 on the punchlines (1.3x, 1.25x, 1.2x on the CTA); insertBroll ×2 on concrete nouns ('empty shop window', 'laptop sales dashboard'); addBackgroundMusic('upbeat hip hop', ducked, -20 dB); autoSoundDesign (whooshes on B-roll, pops on titles).",
    },
  ],
};

export const CALM_EDUCATIONAL: StylePlaybook = {
  id: "calm_educational",
  version: "1.0.0",
  label: "calm and clear (explainer)",
  matches: /\b(calm|clean|educational|explain\w*|tutorial|how[- ]to|lesson|ali abdaal|vox|minimal|subtle|professional|relaxed|chill)\b/i,
  targets: {
    maxStaticSec: 7,
    cutsPerMin: [2, 10],
    zoomsPerMin: [0.5, 2.5],
    zoomScale: [1.08, 1.25],
    captionTemplate: "GLASS_PILL",
    captionTemplatesOk: ["GLASS_PILL", "KEYWORD_POP", "MINIMAL_CLEAN", "KARAOKE_SWEEP"],
    brollPerMin: [1, 4],
    brollMaxShare: 0.3,
    musicDb: [-28, -20],
    sfxPerMin: [0, 3],
    pauseCutSec: 0.6,
  },
  craft: [
    "Clarity first: breath-aware cuts keeping natural breathing room (cut pauses over 0.6 s with 80–120 ms padding + crossfades, never mid-syllable).",
    "Calm, readable captions (2–4 words, sentence case, comfortable CPS), never over faces or the thing being shown.",
    "Eye-line locked gentle zooms (1.08–1.25×) only where a detail must be seen; reset cleanly to 1.0× on topic shifts.",
    "Step titles or lower thirds for structure ('Step 1', key numbers as brief stat callouts); J/L-cut explanatory B-roll or diagrams held 2.0–3.5 s with Ken Burns on stills.",
    "Soft podcast-EQ music bed well under the voice; restrained SFX (never stacked within 3 s).",
  ],
  examples: [
    {
      input: "50 s 16:9 screen tutorial, 'clean this tutorial up and add captions'",
      ops: "removeSilences(0.6); cut the repeated explanation of step two (story pass); autoCaptions(template GLASS_PILL, position low, 3 words); addText 'Step 1/2/3' at each step for 2 s; addZoom ×2 (1.2x) onto the button being clicked; addBackgroundMusic('soft lo-fi', ducked, -24 dB).",
    },
  ],
};

export const CINEMATIC_VLOG: StylePlaybook = {
  id: "cinematic_vlog",
  version: "1.0.0",
  label: "cinematic vlog",
  matches: /\b(cinematic|vlog|travel|moody|film(ic)?|aesthetic|montage|b[- ]?roll heavy|story ?telling|day in (my|the) life)\b/i,
  targets: {
    maxStaticSec: 5,
    cutsPerMin: [6, 24],
    zoomsPerMin: [0, 1.5],
    zoomScale: [1.05, 1.2],
    captionTemplate: "CINEMA_SUBTITLE",
    captionTemplatesOk: ["CINEMA_SUBTITLE", "LUXE_REVEAL", "MINIMAL_CLEAN", "GLASS_PILL"],
    brollPerMin: [0, 3],
    brollMaxShare: 0.25,
    musicDb: [-20, -12],
    sfxPerMin: [1, 6],
    pauseCutSec: 0.8,
  },
  craft: [
    "The creator's own footage IS the B-roll: keep the visual shots, do not cut silences that carry pictures.",
    "Music leads: a bed that fits the mood, cuts landing on the beat, the voice ducks it.",
    "Few or no zooms; slow, gentle ones only (1.05-1.2x).",
    "Small, elegant subtitles; a colour grade that ties the shots together.",
    "Ambient and transition sounds (whoosh, swell) on scene changes, not on every line.",
  ],
  examples: [
    {
      input: "40 s travel vlog, many handheld shots, little speech, 'make it a punchy travel vlog with music'",
      ops: "removeSilences(0.8) only where nothing visual happens; addBackgroundMusic('upbeat travel acoustic', ducked, -16 dB); cuts on the beat; autoCaptions(template CINEMA_SUBTITLE) on the voice lines; applyFilter warm film grade; addTransition crossfades between locations; autoSoundDesign (whooshes on scene changes).",
    },
  ],
};

export const PODCAST_CLIP: StylePlaybook = {
  id: "podcast_clip",
  version: "1.0.0",
  label: "podcast / interview clip",
  matches: /\b(podcast|interview|conversation|guest|host|two speakers|panel|q ?& ?a)\b/i,
  targets: {
    maxStaticSec: 6,
    cutsPerMin: [3, 14],
    zoomsPerMin: [1, 4],
    zoomScale: [1.1, 1.3],
    captionTemplate: "KARAOKE_SWEEP",
    captionTemplatesOk: ["KARAOKE_SWEEP", "SPOTLIGHT_WORD", "PODCAST_DUO", "GLASS_PILL"],
    brollPerMin: [0, 2],
    brollMaxShare: 0.15,
    musicDb: [-30, -22],
    sfxPerMin: [0, 2],
    pauseCutSec: 0.5,
  },
  craft: [
    "Follow whoever is speaking (reframe track on 9:16); cut dead gaps between question and answer with 80–120 ms breath padding and 40 ms audio crossfades.",
    "Open on the guest's strongest line; never cut an answer mid-sentence or remove a dramatic pre-punchline pause.",
    "Bold karaoke captions with semantic emphasis; label speakers cleanly when diarization labels are present.",
    "Eye-line locked punch-ins on emotional or surprising lines (1.1–1.3×), alternating tight/wide without stacking zooms < 4 s apart; little B-roll, faces carry the story.",
    "Music very low or none; warm voice clarity, zero SFX clutter.",
  ],
  examples: [
    {
      input: "60 s two-speaker 16:9 interview, 'vertical clip for shorts with captions'",
      ops: "reframeSubject(9:16, mode track); removeSilences(0.5) on the question/answer gaps; autoCaptions(template KARAOKE_SWEEP); addZoom ×2 (1.2x) on the guest's punchlines; addText hook title from the guest's first line, 0-2 s.",
    },
  ],
};

export const STYLE_PLAYBOOKS: StylePlaybook[] = [FAST_HYPE, CALM_EDUCATIONAL, CINEMATIC_VLOG, PODCAST_CLIP];
