/**
 * Official Curated Video Templates Catalog (11 Reel-Ready Templates across Normal / 2D / 3D tiers).
 * Official templates ship read-only for all users, with pre-rendered 9:16 showcase videos hosted on R2 CDN.
 */
import type { PublicVideoEditingStyle } from './video-agent-styles.service';

export type TemplateRenderMode = 'normal' | '2d' | '3d';

export interface OfficialTemplateDefinition {
    slug: string;
    name: string;
    description: string;
    renderMode: TemplateRenderMode;
    guidelinesPrompt: string;
    colorGuidelines: string;
    defaultSkillIds: string[];
    preferredAspectRatio: '9:16' | '16:9' | '1:1' | 'original';
    preferredVoiceMode: 'ai_voice' | 'custom_audio' | 'original_audio' | 'silent';
    preferredVoiceId: string;
    upscaleQuality: 'hd_1080' | 'uhd_2k';
    useStockImages: boolean;
    useBackgroundMusic: boolean;
    useSoundEffects: boolean;
    useVideoEffects: boolean;
    stabilizeVideo: boolean;
    /** Brief showcase script/prompt used when pre-rendering the official 9:16 preview reel */
    showcasePrompt: string;
}

export const OFFICIAL_TEMPLATES: OfficialTemplateDefinition[] = [
    // ── NORMAL TIER (3 Fast Instagram / Creator Reels) ───────────────────────
    {
        slug: 'official_normal_clean_captions',
        name: 'Clean Creator Reels',
        description: 'Fast Instagram-style Reel with silence jump-cuts, sharp word-by-word pill captions, and punchy contrast.',
        renderMode: 'normal',
        guidelinesPrompt:
            'Tighten pauses cleanly with 0.08s breathing room. Apply crisp centered Spotlight pill captions with bold active-word highlight and high readability inside 9:16 safe zones. Keep colors neutral obsidian dark pill + crisp white + bright amber highlight.',
        colorGuidelines: 'Pill: #111827 (88% opacity), Text: #FFFFFF, Active word: #F59E0B',
        defaultSkillIds: ['builtin:reel-silence-trim', 'builtin:reel-kinetic-captions', 'builtin:reel-caption-sync-engine'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: false,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            '3-second creator hook: "Most creators lose 40% of retention in frame one because they leave dead air. Trim pauses automatically, pop clean spotlight captions, and hold viewers through the final CTA."',
    },
    {
        slug: 'official_normal_pop_callout',
        name: 'Metric Pop & Callout Cut',
        description: 'Clean talking-head or script Reel accented with bold vector metric stamps, checkmarks, and smooth jump-cuts.',
        renderMode: 'normal',
        guidelinesPrompt:
            'Pace briskly with zero dead air. Accent key numbers, comparisons, and steps using HyperFrames high-contrast SVG callout cards and stamp pops without cluttering the speaker.',
        colorGuidelines: 'Surface: #FFFFFF / #0F172A, Primary Ink: #111827, Accent: #10B981 Emerald & #F97316 Coral',
        defaultSkillIds: ['builtin:reel-silence-trim', 'builtin:hyperframes-callout-cards', 'builtin:reel-talking-head-card'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            'Fast 10s showcase: "Turn flat talking points into 3x clearer Reels: highlight 48% growth stats with crisp vector metric cards, punchy SFX pops, and sharp timed captions."',
    },
    {
        slug: 'official_normal_podcast_broll',
        name: 'Podcast & Editorial Cut',
        description: 'Studio podcast & voiceover format combining warm waveform accents, quote cards, and CC0 editorial imagery.',
        renderMode: 'normal',
        guidelinesPrompt:
            'Deliver warm conversational pacing with dual-tone Podcast Duo captions, clean framed archival/editorial image inserts, and EBU R128 broadcast voice clarity.',
        colorGuidelines: 'Backdrop: #FAF7F2 Cream / #1C1917 Charcoal, Accent: #D97706 Warm Amber',
        defaultSkillIds: ['builtin:reel-kinetic-captions', 'builtin:stock-broll-card-compositor', 'builtin:audio-pacing-sfx-mastering'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: true,
        useBackgroundMusic: false,
        useSoundEffects: false,
        useVideoEffects: false,
        stabilizeVideo: false,
        showcasePrompt:
            'Calm studio voiceover clip: "Why the best founders record raw voice memos first: crystal audio clarity paired with framed visual proof beats over-edited noise every single time."',
    },

    // ── 2D TIER (5 Remotion + GSAP + Motion Graphics Studios) ──────────────
    {
        slug: 'official_2d_editorial_white_orange',
        name: 'White & Orange Studio',
        description: 'Bright Studio White canvas with sharp charcoal typography, Warm Orange highlights, and sleek kinetic slide cards.',
        renderMode: '2d',
        guidelinesPrompt:
            'Crisp light Studio White (#FFFFFF / #F8FAFC) canvas, sharp Charcoal (#18181B) typography, soft card surfaces (#F4F4F5), and bold Warm Orange (#EA580C) highlights. Zero-blank frame 0 hook, generous >=35% whitespace, smooth eased motion.',
        colorGuidelines: 'Background: #FFFFFF / #F8FAFC, Text: #18181B, Accent: #EA580C Warm Orange',
        defaultSkillIds: ['builtin:2d-animation', 'builtin:gsap-deterministic-timelines', 'builtin:hyperframes-callout-cards'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            'Clean 2D motion showcase: "Build studio-clean explainers in seconds: crisp white editorial cards, sharp charcoal type, warm orange accents, and butter-smooth spring choreography."',
    },
    {
        slug: 'official_2d_kinetic_saas_bento',
        name: 'SaaS Bento Explainer',
        description: 'Apple & Stripe-style Bento grid UI panels, staggered workflow nodes, animated cursors, and clean dark/slate glass.',
        renderMode: '2d',
        guidelinesPrompt:
            'Design crisp Bento UI cards with 1px hairline borders, animated cursor clicks, staggered GSAP workflow connectors, live number counters, and clean monospace UI labels. Avoid blur filters; use solid crisp card fills.',
        colorGuidelines: 'Canvas: #0B1120 Slate, Cards: #111827 with #1F2937 hairline border, Accent: #38BDF8 Sky & #22C55E Green',
        defaultSkillIds: ['builtin:bento-ui-saas-explainer', 'builtin:gsap-deterministic-timelines', 'builtin:lottie-and-framer-motion'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            'SaaS explainer demo: "Automate your entire content pipeline: watch leads route from capture to CRM in a sleek modular Bento workflow with live conversion metrics."',
    },
    {
        slug: 'official_2d_animated_data_story',
        name: 'Vox Data Storytelling',
        description: 'Documentary-grade animated bar/line charts, map pins, highlight sweeps, and crisp paper-linen textures.',
        renderMode: '2d',
        guidelinesPrompt:
            'Tell visual stories with progressive SVG line/bar chart draws, marker highlight sweeps over headlines, archival card cutouts, and calm authoritative pacing.',
        colorGuidelines: 'Canvas: #F5F2EB Warm Paper, Ink: #141413, Highlight Marker: #FACC15 Yellow & #DC2626 Crimson',
        defaultSkillIds: ['builtin:arch-diagram', 'builtin:gsap-deterministic-timelines', 'builtin:design-storytelling'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: true,
        useBackgroundMusic: false,
        useSoundEffects: false,
        useVideoEffects: false,
        stabilizeVideo: false,
        showcasePrompt:
            'Editorial data story: "Between 2022 and 2026, short-form retention shifted dramatically—let animated charts and highlighted headlines prove the trend in 10 seconds."',
    },
    {
        slug: 'official_2d_founder_split_presenter',
        name: 'Founder Split Character',
        description: 'Dynamic split-screen presenter stage pairing a lip-synced speaking host above interactive diagram slides.',
        renderMode: '2d',
        guidelinesPrompt:
            'Compose a balanced split-screen presenter stage: upper visual proof / animated whiteboard / Bento diagram paired cleanly with a synchronized speaking character and crisp lower captions.',
        colorGuidelines: 'Upper Stage: #F8FAFC / #EEF2FF, Divider: #E2E8F0, Accent: #6366F1 Indigo & #F59E0B Amber',
        defaultSkillIds: ['builtin:split-screen-character-presenter', 'builtin:character-rig-acting', 'builtin:2d-animation'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: false,
        stabilizeVideo: false,
        showcasePrompt:
            'Founder explainer: "Here is the 3-step framework top creators use every morning: hook with contrast, prove with visuals, and close with one clear action."',
    },
    {
        slug: 'official_2d_bold_contrast_hook',
        name: 'Bold Contrast Hook',
        description: 'High-retention Midnight Noir & Electric Lime visuals with countdown rings, strike-through reframes, and zoom punches.',
        renderMode: '2d',
        guidelinesPrompt:
            'Lead Frame 0 with massive kinetic headline, countdown ring / strike-through reframe within first 2.5 seconds, whip-pan transitions, rubber stamps, and fast retention interrupts.',
        colorGuidelines: 'Canvas: #09090B Noir, Ink: #FAFAFA, Accent: #A3E635 Electric Lime & #EF4444 Alert Red',
        defaultSkillIds: ['builtin:motionmaxxing-kinetic-polish', 'builtin:base-shortcraft-retention', 'builtin:kinetic-carousel-reels'],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            'High-energy hook showcase: "Stop starting videos with slow fades. Hit Frame Zero with bold contrast, strike-through myths fast, and lock attention to the end."',
    },

    // ── 3D TIER (3 Creator/Pro Three.js + Blender + RBX Studios) ─────────────
    {
        slug: 'official_3d_pbr_cinematic',
        name: '3D Cinematic PBR World',
        description: 'Photoreal Three.js / R3F environment with atmospheric sky, warm/cool lighting split, water/terrain shaders & filmic bloom.',
        renderMode: '3d',
        guidelinesPrompt:
            'Render rich Three.js + R3F PBR environment using threeStage helpers: procedural weathered materials, atmospheric sky/haze, warm vs cool rim light split, smooth camera spline, N8AO ambient occlusion, and ACESFilmic bloom.',
        colorGuidelines: 'Atmosphere: Deep Twilight Teal #0F172A + Warm Amber Key #F59E0B + Sky Fill #38BDF8',
        defaultSkillIds: [
            'builtin:3d-pbr-cinematic-engine',
            'builtin:3d-world-realism-shaders',
            'builtin:3d-cinematic-lookdev',
            'builtin:r3f-postprocessing-pipeline',
        ],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            'Cinematic 3D camera sweep over a glowing futuristic beacon rising out of misty ocean swells at golden dusk with dramatic warm key light and subtle particle embers.',
    },
    {
        slug: 'official_3d_engineering_cutaway',
        name: '3D Product & Cutaway',
        description: 'Exploded mechanical/product cutaway with transparent glass housings, flow arrows, metallic PBR, and precision labels.',
        renderMode: '3d',
        guidelinesPrompt:
            'Build clean 3D studio product/mechanism showcase with Blender/Three.js exploded cutaway views, glass outer casing, brushed metal & emissive energy core, smooth orbit camera spline, and technical callout pins.',
        colorGuidelines: 'Studio Backdrop: #0F141E Clean Slate, Metal: Chrome & #38BDF8 Cyan Core',
        defaultSkillIds: [
            'builtin:3d-engineering-cutaway-kit',
            'builtin:blender-headless-cgi',
            'builtin:3d-pbr-cinematic-engine',
            'builtin:rapier-physics-simulation',
        ],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: false,
        stabilizeVideo: false,
        showcasePrompt:
            'Exploded 3D engineering turbine cutaway showing translucent outer housing, spinning metallic rotor blades, glowing airflow arrows, and clean spec callouts.',
    },
    {
        slug: 'official_3d_blocky_story',
        name: '3D Blocky Story World',
        description: 'Stylized 3D character world with rigged blocky avatars, comic multi-beat camera cuts, and procedural SFX.',
        renderMode: '3d',
        guidelinesPrompt:
            'Use rbx-render or stylized blocky 3D diorama world with expressive character rigs, clear overhead floating rules/props, punchy comedic beat cuts, and playful sound effects.',
        colorGuidelines: 'Vivid World: #0EA5E9 Sky Blue, #FACC15 Gold & #F43F5E Coral',
        defaultSkillIds: [
            'builtin:3d-blocky-story-engine',
            'builtin:tonejs-and-procedural-sfx',
            'builtin:3d-pbr-cinematic-engine',
        ],
        preferredAspectRatio: '9:16',
        preferredVoiceMode: 'ai_voice',
        preferredVoiceId: 'auto',
        upscaleQuality: 'hd_1080',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: true,
        useVideoEffects: true,
        stabilizeVideo: false,
        showcasePrompt:
            'Playful 3D blocky character standing inside a bright stylized street diorama when floating neon rule signs drop from the sky with comic camera zooms.',
    },
];

const OFFICIAL_MAP = new Map<string, OfficialTemplateDefinition>(
    OFFICIAL_TEMPLATES.map((t) => [t.slug, t])
);

export function findOfficialTemplateBySlug(slug?: string | null): OfficialTemplateDefinition | null {
    const clean = String(slug || '').trim();
    if (!clean) return null;
    return OFFICIAL_MAP.get(clean) || null;
}

export function buildOfficialPreviewR2Keys(slug: string): { videoKey: string; thumbKey: string } {
    return {
        videoKey: `official-templates/${slug}/preview.mp4`,
        thumbKey: `official-templates/${slug}/thumb.jpg`,
    };
}

export function toPublicOfficialTemplate(
    def: OfficialTemplateDefinition,
    opts?: {
        defaultOfficialSlug?: string | null;
        videoUrl?: string | null;
        thumbUrl?: string | null;
        hasCapsule?: boolean;
        capsuleSummaryMd?: string | null;
        capsuleRenderCount?: number;
    }
): PublicVideoEditingStyle {
    return {
        id: def.slug,
        name: def.name,
        description: def.description,
        guidelinesPrompt: def.guidelinesPrompt,
        colorGuidelines: def.colorGuidelines,
        renderMode: def.renderMode,
        isOfficial: true,
        officialSlug: def.slug,
        previewVideoUrl: opts?.videoUrl || `/api/v1/video-agent/templates/official/${encodeURIComponent(def.slug)}/media?kind=video`,
        previewThumbUrl: opts?.thumbUrl || `/api/v1/video-agent/templates/official/${encodeURIComponent(def.slug)}/media?kind=thumb`,
        referenceAssets: [],
        defaultSkillIds: def.defaultSkillIds,
        linkedCharacterId: null,
        useBrandIdentity: true,
        preferredAspectRatio: def.preferredAspectRatio,
        preferredDurationSec: null,
        preferredVoiceMode: def.preferredVoiceMode,
        preferredVoiceId: def.preferredVoiceId,
        preferredVoiceStyle: null,
        upscaleQuality: def.upscaleQuality,
        enhanceMedia: true,
        denoiseVoice: true,
        enhanceBeauty: true,
        stabilizeVolume: true,
        stabilizeVideo: def.stabilizeVideo,
        useStockImages: def.useStockImages,
        useBackgroundMusic: def.useBackgroundMusic,
        useSoundEffects: def.useSoundEffects,
        useVideoEffects: def.useVideoEffects,
        toolOverridesJson: {},
        learnedNotesMd: opts?.capsuleSummaryMd || null,
        usageCount: opts?.capsuleRenderCount ?? 0,
        isDefault: opts?.defaultOfficialSlug === def.slug,
        hasCapsule: Boolean(opts?.hasCapsule),
        lastUsedAt: null,
        createdAt: '2027-01-01T00:00:00.000Z',
    };
}
