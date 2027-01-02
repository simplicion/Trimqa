#!/usr/bin/env node
/**
 * Phase 1 Script Pre-Flight & Phase 1.5 Surgical Director Agent.
 *
 * Subcommands:
 *   node director-plan.mjs --prep-script   (writes script.txt when prompt carries explicit narration)
 *   node director-plan.mjs --plan          (runs after enhance-media/tts/whisper -> emits director_plan.json + director_capabilities.json)
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const WORKSPACE = process.env.TRIMQA_WORKSPACE || '/workspace';
const PROJECT_DIR = path.join(WORKSPACE, 'project');
const REQUEST_PATH = process.env.REQUEST_JSON || path.join(WORKSPACE, 'REQUEST.json');
const CAPABILITIES_SRC = process.env.CAPABILITIES_JSON || '/opt/video-tools/CAPABILITIES.json';
const SKILLS_DIR = process.env.VIDEO_SKILLS_DIR || '/opt/video-skills';

const THREE_D_TOOLS = new Set([
  'threejs_r3f_postprocessing',
  'rapier3d',
  'blender',
  'rbx_story_engine',
  'engineering_cutaway_3d',
  'gl_html_renderer',
]);

const NORMAL_ONLY_BLOCKED = new Set([
  ...THREE_D_TOOLS,
  'manim',
  'moviepy',
]);

/** Extracts verbatim spoken narration from prompt when user supplied direct script lines rather than a topic instruction. */
export function extractExplicitNarrationScript(prompt, explicitNarration = '') {
  const explicit = String(explicitNarration || '').trim();
  if (explicit.length >= 12) return explicit;

  const raw = String(prompt || '').trim();
  if (!raw || raw.length < 18) return null;

  // Explicit labeled Voiceover / Narration / Script sections (stop before visual/stage markers)
  const labeled = raw.match(/\b(?:script|voiceover|narration|spoken\s*script)\s*:\s*([\s\S]+)/i);
  if (labeled) {
    const cleaned = labeled[1]
      .split(/\r?\n\s*(?:visuals?|visual\s*direction|scene\s*\d*|notes?|style|colors?|cta\s*card)\s*:/i)[0]
      .trim();
    if (cleaned.length >= 12) return cleaned;
  }

  // Quoted monologue/hook lines inside a directive prompt (only when explicitly introducing spoken/script copy)
  const quoted = [...raw.matchAll(/["“]([^"”]{24,1200})["”]/g)].map((m) => m[1].trim());
  if (
    quoted.length > 0 &&
    /\b(hook|say|saying|speak|script|voiceover|narration)\b/i.test(raw) &&
    !/\b(button|cta|badge|label|title|heading)\b/i.test(raw)
  ) {
    return quoted.join(' ');
  }

  // Topic directives ("Create...", "Explain...", "Show...", "Turn...") leave scripting to CLI or LLM script generator
  const isDirective =
    /^(?:create|make|build|generate|render|design|enhance|explain|show|tell|turn|convert|animate|describe|highlight|summarize|write|produce|craft|give)\b/i.test(
      raw
    ) || /\b(?:explain\s+why|show\s+how|video\s+about|reel\s+about|with\s+(?:clean|bold|minimal)\s+(?:cards?|captions?|visuals?))\b/i.test(raw);
  if (isDirective) return null;

  // Direct prose narration text (at least 6 words and contains sentence punctuation or multiple clauses)
  if (raw.split(/\s+/).length >= 6) return raw;
  return null;
}

function readAudioDurationSec(projectDir, workspaceDir, fallbackSec = 30) {
  const capPath = path.join(projectDir, 'captions.json');
  if (fs.existsSync(capPath)) {
    try {
      const cap = JSON.parse(fs.readFileSync(capPath, 'utf8'));
      const words = Array.isArray(cap?.words) ? cap.words : [];
      if (words.length > 0) {
        const last = words[words.length - 1];
        const end = Number(last?.end || cap?.duration || 0);
        if (Number.isFinite(end) && end > 0.5) return { durationSec: end, captions: cap };
      }
      if (Number.isFinite(Number(cap?.duration)) && Number(cap.duration) > 0.5) {
        return { durationSec: Number(cap.duration), captions: cap };
      }
    } catch {}
  }

  // Probe vo.wav or primary media file in public/
  const candidates = [path.join(projectDir, 'vo.wav')];
  const pubDir = path.join(projectDir, 'public');
  if (fs.existsSync(pubDir)) {
    for (const f of fs.readdirSync(pubDir)) {
      if (/\.(mp4|mov|webm|mp3|wav|m4a|aac|ogg)$/i.test(f)) {
        candidates.push(path.join(pubDir, f));
      }
    }
  }
  for (const cand of candidates) {
    if (!fs.existsSync(cand)) continue;
    try {
      const out = execFileSync(
        'ffprobe',
        ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=noprint_wrappers=1:nokey=1', cand],
        { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }
      ).trim();
      const dur = Number(out);
      if (Number.isFinite(dur) && dur > 0.5) return { durationSec: dur, captions: null };
    } catch {}
  }

  const clipsPath = path.join(workspaceDir, 'assets', 'CLIPS_ANALYSIS.json');
  if (fs.existsSync(clipsPath)) {
    try {
      const cl = JSON.parse(fs.readFileSync(clipsPath, 'utf8'));
      const dur = Number(cl?.totalDurationSec || cl?.durationSec || 0);
      if (Number.isFinite(dur) && dur > 0.5) return { durationSec: dur, captions: null };
    } catch {}
  }

  return { durationSec: Math.max(8, Number(fallbackSec) || 30), captions: null };
}

/** Groups captions.json word timestamps into crisp 3-5s studio visual beats. */
export function buildTimeLockedBeatSheet({ captions, durationSec, prompt, renderMode, toolsAllowed }) {
  const totalDur = Math.max(4, Number(durationSec) || 30);
  const fps = 30;
  const words = Array.isArray(captions?.words) ? captions.words : [];

  if (words.length >= 4) {
    const beats = [];
    let segWords = [];
    let segStart = Number(words[0]?.start ?? 0);

    const flushBeat = (endSec) => {
      if (segWords.length === 0) return;
      const text = segWords.map((w) => String(w.word || w.text || '').trim()).filter(Boolean).join(' ');
      const idx = beats.length + 1;
      const startFrame = Math.max(0, Math.round(segStart * fps));
      const endFrame = Math.max(startFrame + 15, Math.round(endSec * fps));
      const headline = text.split(/\s+/).slice(0, 5).join(' ').replace(/[.,!?;:]+$/, '');
      const toolHint =
        idx === 1
          ? (toolsAllowed.includes('shortcraft') ? 'shortcraft' : toolsAllowed[0] || 'ffmpeg')
          : toolsAllowed.includes('hyperframes') && /\d|%|\$|x\b/i.test(text)
            ? 'hyperframes'
            : toolsAllowed.includes('gsap')
              ? 'gsap'
              : toolsAllowed[0] || 'remotion';
      beats.push({
        beatIndex: idx,
        startSec: Number(segStart.toFixed(2)),
        endSec: Number(endSec.toFixed(2)),
        startFrame,
        endFrame,
        headline,
        transcriptExcerpt: text,
        visualBeat: idx === 1 ? 'Frame-0 Hero Hook Card (opacity >= 0.9 at frame 0)' : `Synced Visual Beat #${idx}`,
        toolHint,
      });
    };

    for (let i = 0; i < words.length; i++) {
      const w = words[i];
      const txt = String(w?.word || w?.text || '').trim();
      const wst = Number(w?.start ?? segStart);
      const wen = Number(w?.end ?? wst + 0.25);
      if (segWords.length === 0) segStart = wst;
      segWords.push(w);
      const elapsed = wen - segStart;
      const isBreak = /[.!?]$/.test(txt) && elapsed >= 2.2;
      const hitCap = elapsed >= 4.2 || segWords.length >= 14;
      if ((isBreak || hitCap) && i < words.length - 1) {
        flushBeat(wen);
        segWords = [];
      }
    }
    if (segWords.length > 0) {
      const lastEnd = Math.max(totalDur, Number(segWords[segWords.length - 1]?.end ?? totalDur));
      flushBeat(lastEnd);
    }
    if (beats.length > 0) return beats;
  }

  // Fallback synthetic beat sheet aligned to target duration when audio/captions unavailable yet
  const targetCount = Math.max(3, Math.min(8, Math.round(totalDur / 4.5)));
  const slice = totalDur / targetCount;
  const snippet = String(prompt || 'Studio Visual').replace(/\s+/g, ' ').trim();
  const beats = [];
  for (let i = 0; i < targetCount; i++) {
    const startSec = Number((i * slice).toFixed(2));
    const endSec = Number(((i + 1) * slice).toFixed(2));
    beats.push({
      beatIndex: i + 1,
      startSec,
      endSec,
      startFrame: Math.round(startSec * fps),
      endFrame: Math.max(Math.round(startSec * fps) + 15, Math.round(endSec * fps)),
      headline: i === 0 ? snippet.split(/\s+/).slice(0, 5).join(' ') : `Beat ${i + 1}`,
      transcriptExcerpt: '',
      visualBeat:
        i === 0
          ? `Frame-0 ${renderMode.toUpperCase()} Hero Hook (immediate reveal)`
          : i === targetCount - 1
            ? 'Closing Proof & CTA Frame'
            : `Pattern-Interrupt Beat #${i + 1}`,
      toolHint: toolsAllowed[i % Math.max(1, toolsAllowed.length)] || 'remotion',
    });
  }
  return beats;
}

export function buildSurgicalDirectorPlan({
  request,
  capabilitiesJson,
  hasCaptions,
  captions,
  durationSec,
  hasTemplateMemory,
  customSkillPaths = [],
  existingSkillFiles = null,
  forceCliFallback = false,
}) {
  const ins = request?.instructions && typeof request.instructions === 'object' ? request.instructions : {};
  const toolPlan = ins?.toolPlan && typeof ins.toolPlan === 'object' ? ins.toolPlan : {};
  const rawInput = String(ins.inputMode || 'script').toLowerCase().trim();
  const inputMode = rawInput === 'audio' ? 'voice' : rawInput;
  const renderMode = ['normal', '2d', '3d'].includes(String(ins.renderMode || '').toLowerCase())
    ? String(ins.renderMode).toLowerCase()
    : '2d';
  const promptLower = String(request?.prompt || '').toLowerCase();

  const rawOverrides =
    ins.toolOverrides && typeof ins.toolOverrides === 'object' && Object.keys(ins.toolOverrides).length > 0
      ? ins.toolOverrides
      : ins.editingStyle?.toolOverridesJson && typeof ins.editingStyle.toolOverridesJson === 'object'
        ? ins.editingStyle.toolOverridesJson
        : {};
  const forceOnTools = Object.entries(rawOverrides)
    .filter(([, v]) => v === true)
    .map(([k]) => String(k))
    .filter((k) => (renderMode === 'normal' ? !NORMAL_ONLY_BLOCKED.has(k) : renderMode === '2d' ? !THREE_D_TOOLS.has(k) : true));
  const forceOffTools = new Set(
    Object.entries(rawOverrides)
      .filter(([, v]) => v === false)
      .map(([k]) => String(k))
  );

  // Strictly tier-filter allowed tools (3D tools NEVER appear on normal/2d jobs)
  const rawSelected = Array.isArray(toolPlan.selectedTools) ? toolPlan.selectedTools.map(String) : ['remotion', 'ffmpeg'];
  let filteredTools = rawSelected.filter((id) => {
    if (forceOffTools.has(id)) return false;
    if (renderMode === 'normal') return !NORMAL_ONLY_BLOCKED.has(id);
    if (renderMode === '2d') return !THREE_D_TOOLS.has(id);
    return true;
  });

  // Base surgical tools before capping auto suggestions to 5, then append force-on overrides cleanly
  if (renderMode === 'normal' && !forceCliFallback) {
    if (!filteredTools.includes('ffmpeg') && !forceOffTools.has('ffmpeg')) filteredTools.unshift('ffmpeg');
    if (ins.useSoundEffects === true || ins.useBackgroundMusic === true) {
      if (!filteredTools.includes('sfx_tonejs') && !forceOffTools.has('sfx_tonejs')) filteredTools.push('sfx_tonejs');
    }
    filteredTools = filteredTools.slice(0, 5);
  } else {
    if (!filteredTools.includes('remotion') && !forceOffTools.has('remotion')) filteredTools.unshift('remotion');
    if (!filteredTools.includes('ffmpeg') && !forceOffTools.has('ffmpeg')) filteredTools.push('ffmpeg');
    filteredTools = filteredTools.slice(0, 5);
  }
  for (const forced of forceOnTools) {
    if (!filteredTools.includes(forced)) filteredTools.push(forced);
  }

  // Decide executionRoute (negation-aware keyword detection + explicit Remotion/CLI fallback)
  const positive3dRequest = /\b3d\b/i.test(promptLower) && !/\b(?:no|without|avoid|skip|not)\s+3d\b/i.test(promptLower);
  const requiresCustomScene =
    forceCliFallback ||
    rawOverrides.remotion === true ||
    forceOnTools.some((t) => ['remotion', 'gsap', 'manim', 'moviepy'].includes(t)) ||
    Boolean(ins.speakingCharacter && inputMode !== 'video') ||
    positive3dRequest ||
    /\b(bento|dashboard|remotion|chart|timeline|split[- ]?screen|blender|manim|recreate)\b/i.test(promptLower) ||
    (filteredTools.includes('remotion') && renderMode !== 'normal');

  let executionRoute = 'creative_build';
  if (
    renderMode === 'normal' &&
    !requiresCustomScene &&
    (inputMode === 'video' || inputMode === 'voice' || (inputMode === 'script' && (hasCaptions || (Array.isArray(ins.sourceAssets) && ins.sourceAssets.some((a) => a?.category === 'image') && String(ins.voiceMode || '').toLowerCase() === 'silent'))))
  ) {
    executionRoute = 'fast_ffmpeg_ass';
  } else if (ins?.capsuleMeta?.hasCapsule === true && hasTemplateMemory) {
    executionRoute = 'capsule_delta';
  } else if (!forceCliFallback && !requiresCustomScene && toolPlan.executionRoute === 'fast_ffmpeg_ass' && renderMode === 'normal') {
    executionRoute = 'fast_ffmpeg_ass';
  }

  // Filter capabilities index strictly to active tier
  const allCapTools = Array.isArray(capabilitiesJson?.tools) ? capabilitiesJson.tools : [];
  const tierCapabilities = {
    renderMode,
    tools: allCapTools.filter((t) => {
      const id = String(t?.id || '');
      if (renderMode === 'normal') return !NORMAL_ONLY_BLOCKED.has(id);
      if (renderMode === '2d') return !THREE_D_TOOLS.has(id);
      return true;
    }),
  };

  // Pick 2–4 surgical skill file pointers matching active tier & tools
  const candidateSlugs = Array.isArray(toolPlan.skillSlugs) ? toolPlan.skillSlugs.map(String) : [];
  const skillPaths = [];
  for (const slug of candidateSlugs) {
    if (renderMode !== '3d' && /^(3d-|r3f-|rapier-|blender-|webgl-)/.test(slug)) continue;
    const abs = path.join(SKILLS_DIR, `${slug}.md`);
    const exists = existingSkillFiles ? existingSkillFiles.has(abs) : fs.existsSync(abs);
    if (exists && !skillPaths.includes(abs)) {
      skillPaths.push(abs);
    }
    if (skillPaths.length >= 4) break;
  }
  for (const customAbs of customSkillPaths) {
    if (!skillPaths.includes(customAbs)) skillPaths.push(customAbs);
  }

  const fps = 30;
  const durationFrames = Math.max(60, Math.round(Number(durationSec || 30) * fps));
  const beatSheet = buildTimeLockedBeatSheet({
    captions,
    durationSec,
    prompt: request?.prompt || '',
    renderMode,
    toolsAllowed: filteredTools,
  });

  return {
    directorPlan: {
      version: 1,
      inputMode,
      renderMode,
      executionRoute,
      hasPreFlightAudio: Boolean(hasCaptions),
      actualAudioDurationSec: Number(Number(durationSec || 30).toFixed(2)),
      fps,
      durationFrames,
      toolsAllowedForThisJob: filteredTools,
      skillsToRead: skillPaths,
      beatSheet,
    },
    tierCapabilities,
  };
}

function formatPromptKbSafe(lines) {
  return lines.filter((l) => l !== '').join('\n') + '\n';
}

export function buildLeanAgentPrompt({
  request,
  directorPlan,
  hasCapsule,
  capsuleRenderCount = 0,
  hasCaptionsJson = false,
  hasSkillsIndex = false,
  hasTemplateMd = false,
}) {
  const ins = request?.instructions && typeof request.instructions === 'object' ? request.instructions : {};
  const rev = ins.revisionPlan || null;
  const cap = ins.capsuleMeta || null;
  const renderMode = String(directorPlan?.renderMode || ins.renderMode || '2d');
  const rawMode = String(ins.inputMode || 'script').toLowerCase().trim();
  const inputMode = rawMode === 'audio' ? 'voice' : rawMode;
  const isWarmCapsule =
    (directorPlan?.executionRoute === 'capsule_delta' || Boolean(hasCapsule && cap?.hasCapsule)) &&
    !request?.isRevision &&
    !request?.isResume;

  const allowedTools = Array.isArray(directorPlan?.toolsAllowedForThisJob)
    ? directorPlan.toolsAllowedForThisJob
    : ['remotion', 'ffmpeg'];
  const skillPaths = Array.isArray(directorPlan?.skillsToRead) ? directorPlan.skillsToRead.slice(0, 4) : [];
  const beats = Array.isArray(directorPlan?.beatSheet) ? directorPlan.beatSheet.slice(0, 8) : [];

  const lines = [];
  if (isWarmCapsule) {
    lines.push(
      `WARM CAPSULE WORKSPACE (/workspace/project · used ${Number(capsuleRenderCount || cap?.renderCount || 1)}x):`,
      `Proven scenes live in src/scenes/ & theme in src/theme.tokens.ts & learnings in /workspace/project/TEMPLATE_MEMORY.md.`,
      `Keep proven grammar intact — adapt timeline/copy/assets ONLY to /workspace/REQUEST.json & /workspace/director_plan.json.`
    );
  } else {
    lines.push(
      `Build studio-grade ${renderMode.toUpperCase()} video inside /workspace/project matching /workspace/REQUEST.json & /workspace/director_plan.json.`
    );
  }

  lines.push(
    '',
    'CRITICAL INPUTS:',
    `- Mode: inputMode="${inputMode}", renderMode="${renderMode}", route="${directorPlan?.executionRoute || 'creative_build'}", aspectRatio="${ins.aspectRatio || (inputMode === 'video' ? 'original' : '9:16')}", targetFrames=${directorPlan?.durationFrames || 900}`,
    request?.styleGuide ? `- Template Rules & Colors: ${request.styleGuide}${hasTemplateMd ? ' + /workspace/style/TEMPLATE.md' : ''}` : '',
    request?.characterGuide ? `- Speaking Character: ${request.characterGuide} (sync to captions.json)` : '',
    ins.useBrandIdentity !== false
      ? `- Brand Identity: ENABLED — apply Name/Niche/Tone/Audience/Language/Restrictions from /workspace/PROJECT_CONTEXT.md; take COLORS strictly from Template/prompt.`
      : `- Brand Identity: DISABLED — follow ONLY Template guidelines/colors and prompt.`,
    hasCaptionsJson ? `- Pre-Flight Captions READY: /workspace/project/captions.json (use exact word timestamps!)` : '',
    '',
    'SURGICAL DIRECTOR PLAN (/workspace/director_plan.json):',
    `- Allowed Tools (${allowedTools.length}): ${allowedTools.join(', ')} (spec: /workspace/director_capabilities.json)`,
    ...skillPaths.map((p) => `- Read matching skill: ${p}`),
    hasSkillsIndex ? `- Custom/Active Skill Index: /workspace/skills/INDEX.md` : ''
  );

  if (beats.length > 0 && !isWarmCapsule) {
    lines.push('- Time-Locked Beat Sheet:');
    for (const b of beats) {
      lines.push(`  [${b.startSec}s–${b.endSec}s | f${b.startFrame}..${b.endFrame}] ${b.headline} (${b.toolHint})`);
    }
  }

  if (isWarmCapsule) {
    lines.push(
      '',
      'WARM DELTA RULES & FINALIZE:',
      `- Keep Frame 0 visible (>=0.90), no blur/heavy shadows; audio=${hasCaptionsJson ? 'pre-flight vo.wav+captions.json' : 'preserve/tts-generate'}; safe zones.${renderMode === '3d' ? ' 3D=--gl=swangle.' : ''}`,
      rev ? `- Revision Tier="${rev.tier}": Keep working scenes intact; patch ONLY requested edits.` : '',
      '- Update Composition.tsx/Root.tsx -> `npx tsc --noEmit` -> `npx remotion still src/index.ts Main --frame=0 /workspace/out/still_0.png --log=error` -> update TEMPLATE_MEMORY.md -> `/usr/local/bin/render-final src/index.ts Main`.'
    );
  } else {
    lines.push(
      '',
      'NON-NEGOTIABLE GUARDRAILS:',
      '1. Zero-Blank Frame 0 (t=0.00s): frame === 0 MUST be visible (opacity >= 0.90) with hero visual & headline.',
      '2. Audio: video=preserve speech; voice=preserve uploaded audio; script=' + (hasCaptionsJson ? 'use pre-flight vo.wav + captions.json.' : 'run `/usr/local/bin/tts-generate` + `/usr/local/bin/whisper-transcribe` before locking duration.'),
      '3. Speed: Zero CSS filter/backdropFilter blur, boxShadow >12px, or radial dot grids.',
      '4. Opt-Ins: Respect useStockImages/useBackgroundMusic/useSoundEffects/useVideoEffects strictly from REQUEST.json.',
      renderMode === '3d'
        ? '5. 3D: Init Three.js inside useLayoutEffect, use recommendRenderQuality(), --gl=swangle, or Blender/rbx-render.'
        : '5. Keep clean >=35% whitespace & 9:16 safe zones (top 140px / bottom 280px).',
      rev ? `6. Revision Tier="${rev.tier}": Keep working scenes intact; patch ONLY requested edits.` : '',
      '',
      'FINALIZE:',
      '- Update src/Composition.tsx & src/Root.tsx cleanly (modular scenes in src/scenes/).',
      '- Run `npx tsc --noEmit` & verify `npx remotion still src/index.ts Main --frame=0 /workspace/out/still_0.png --log=error`.',
      '- Save <=25 line reusable design notes in /workspace/project/TEMPLATE_MEMORY.md + /workspace/out/style_notes.md.',
      '- Run `/usr/local/bin/render-final src/index.ts Main` synchronously so /workspace/out/final.mp4 & thumb.jpg exist.'
    );
  }

  return formatPromptKbSafe(lines);
}

function main() {
  const modeArg = process.argv.includes('--prep-script')
    ? 'prep'
    : process.argv.includes('--prompt')
      ? 'prompt'
      : 'plan';
  if (!fs.existsSync(REQUEST_PATH)) return;
  const request = JSON.parse(fs.readFileSync(REQUEST_PATH, 'utf8'));
  const ins = request?.instructions && typeof request.instructions === 'object' ? request.instructions : {};

  if (modeArg === 'prep') {
    const rawInput = String(ins.inputMode || 'script').toLowerCase().trim();
    const voiceMode = String(ins.voiceMode || 'ai_voice').toLowerCase().trim();
    if ((rawInput === 'script' || !rawInput) && voiceMode !== 'silent') {
      const scriptOut = path.join(PROJECT_DIR, 'script.txt');
      if (!fs.existsSync(scriptOut)) {
        const extracted = extractExplicitNarrationScript(request?.prompt || '', ins.narrationScript || '');
        if (extracted) {
          fs.mkdirSync(PROJECT_DIR, { recursive: true });
          fs.writeFileSync(scriptOut, extracted + '\n', 'utf8');
        }
      }
    }
    return;
  }

  if (modeArg === 'prompt') {
    const dpPath = path.join(WORKSPACE, 'director_plan.json');
    const directorPlan = fs.existsSync(dpPath) ? JSON.parse(fs.readFileSync(dpPath, 'utf8')) : {};
    const promptOut = buildLeanAgentPrompt({
      request,
      directorPlan,
      hasCapsule: fs.existsSync(path.join(PROJECT_DIR, 'TEMPLATE_MEMORY.md')),
      capsuleRenderCount: ins?.capsuleMeta?.renderCount || 0,
      hasCaptionsJson: fs.existsSync(path.join(PROJECT_DIR, 'captions.json')),
      hasSkillsIndex: fs.existsSync(path.join(WORKSPACE, 'skills', 'INDEX.md')),
      hasTemplateMd: fs.existsSync(path.join(WORKSPACE, 'style', 'TEMPLATE.md')),
    });
    process.stdout.write(promptOut);
    return;
  }

  const capSrc = fs.existsSync(CAPABILITIES_SRC) ? JSON.parse(fs.readFileSync(CAPABILITIES_SRC, 'utf8')) : { tools: [] };
  const { durationSec, captions } = readAudioDurationSec(PROJECT_DIR, WORKSPACE, ins.durationSec || 30);
  const customSkillPaths = [];
  const skillsWorkDir = path.join(WORKSPACE, 'skills');
  if (fs.existsSync(skillsWorkDir)) {
    for (const f of fs.readdirSync(skillsWorkDir)) {
      if (f.endsWith('.md') && f !== 'INDEX.md') {
        customSkillPaths.push(path.join('/workspace/skills', f));
      }
    }
  }

  const forceCliFallback = process.argv.includes('--force-cli');
  const { directorPlan, tierCapabilities } = buildSurgicalDirectorPlan({
    request,
    capabilitiesJson: capSrc,
    hasCaptions: Boolean(captions && Array.isArray(captions.words) && captions.words.length > 0),
    captions,
    durationSec,
    hasTemplateMemory: fs.existsSync(path.join(PROJECT_DIR, 'TEMPLATE_MEMORY.md')),
    customSkillPaths,
    forceCliFallback,
  });

  fs.writeFileSync(path.join(WORKSPACE, 'director_plan.json'), JSON.stringify(directorPlan, null, 2) + '\n', 'utf8');
  fs.writeFileSync(path.join(WORKSPACE, 'director_capabilities.json'), JSON.stringify(tierCapabilities, null, 2) + '\n', 'utf8');
}

const isMain = process.argv[1] && import.meta.url === `file://${process.argv[1]}` ||
  (process.argv[1] && process.argv[1].endsWith('director-plan.mjs'));
if (isMain) {
  main();
}
