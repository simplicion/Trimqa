/**
 * Platform Studio agents (on demand, used by the Platform Command Center):
 *
 *  - runPlatformDraftAgent: one idea -> a native post for one platform (ranked hook candidates, script for video,
 *    caption, hashtags, one ask), then scored and linted with the deterministic craft kit.
 *  - runRepurposeAgent: long-form source text -> standalone assets, each tied to a verbatim quote from the source
 *    so nothing can be attributed to the creator that they did not say.
 *
 * Both return real model output validated with zod; there is no canned fallback.
 */
import { z } from 'zod';
import { BeatSheetAnalysis, BeatSheetLinter } from '../../craft/beat-sheet';
import { CopyLintResult, PlatformCopyLinter, splitIntoThread } from '../../craft/copy-linter';
import { buildTimedBeats, inventedFigures, TimedBeat } from '../../craft/craft-review';
import { HOOKS_DATA } from '../../craft/data/hooks.data';
import { HookEvaluation, HookScorer } from '../../craft/hook-scorer';
import { PlatformProfileInput, auditPlatformProfile } from '../../craft/platform-profile-audit';
import { CraftPlatform, PLATFORM_CRAFT } from '../../craft/platform-specs';
import { ProfileAuditReport } from '../../craft/profile-auditor';
import { AiDetectionReport, HumanizerResult, TextHumanizer } from '../../craft/text-humanizer';
import { CHECK_KINDS, CheckKind, CraftSignals, OwnHookOutcome, ReactionReport, craftSignals, simulateReaction } from '../../check/reaction-simulator';
import { runJsonAgent } from '../json-agent';
import { AutopilotError, AutopilotLLM, UsageMeter } from '../llm';
import { skillRegistry } from '../../../skills/skill-registry';
import { buildLanguageDirective } from '../../multilingual';
import type { ContentLanguageSpec } from '@workspace/video-contracts';

export const DRAFT_FORMATS = ['video', 'carousel', 'text'] as const;
export type DraftFormat = (typeof DRAFT_FORMATS)[number];

const DraftSchema = z.object({
    hooks: z.array(z.string().trim().min(3).max(220)).min(2).max(5),
    onScreenHook: z.string().trim().max(120).default(''),
    /** YouTube only. */
    title: z.string().trim().max(120).default(''),
    scriptBeats: z.array(z.string().trim().min(1).max(500)).max(60).default([]),
    loopLine: z.string().trim().max(300).default(''),
    slides: z.array(z.object({ headline: z.string().trim().min(1).max(120), body: z.string().trim().max(400).default('') })).max(16).default([]),
    caption: z.string().trim().min(1).max(5000),
    cta: z.string().trim().min(1).max(300),
    hashtags: z.array(z.string().trim().min(2).max(60)).max(10).default([]),
});

export interface PlatformDraft {
    platform: CraftPlatform;
    format: DraftFormat;
    hooks: HookEvaluation[];
    winningHook: string;
    onScreenHook: string;
    title?: string;
    titleLint?: ReturnType<typeof PlatformCopyLinter.lintYoutubeTitle>;
    script?: { beats: TimedBeat[]; totalSeconds: number; wpm: number; teleprompterText: string };
    slides: { headline: string; body: string }[];
    caption: string;
    cta: string;
    hashtags: string[];
    copyLint: CopyLintResult;
    voice: AiDetectionReport;
    thread?: string[];
    /** Figures in the output that are not in the idea or brand context; shown to the user to verify before posting. */
    unverifiedFigures: string[];
}

const formulaCatalogue = () => (HOOKS_DATA.hooks as { id: number; name: string; template: string }[]).map((h) => `${h.id}. ${h.name}: ${h.template}`).join('\n');
const tidy = (t: string) => TextHumanizer.humanize(t, { typographic: 'dashes', lexical: false }).cleanedText;

export async function runPlatformDraftAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    format: DraftFormat;
    idea: string;
    brandContext: string;
    forbiddenWords?: string[];
    targetSeconds?: number;
    durationMinutes?: number;
    videoForm?: 'short' | 'long';
    slideCount?: number;
    maxTextChars?: number;
    maxParagraphs?: number;
    maxLines?: number;
    keywords?: string[];
    language?: ContentLanguageSpec;
    meter?: UsageMeter;
}): Promise<PlatformDraft> {
    const idea = (params.idea || '').trim();
    if (idea.length < 8) throw new AutopilotError('INVALID_INPUT', 'Describe the idea in at least a few words');
    if (idea.length > 4000) throw new AutopilotError('INVALID_INPUT', 'Idea must be at most 4000 characters');
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const format = params.format;
    if (format === 'carousel' && !spec.carousel) throw new AutopilotError('INVALID_INPUT', `${spec.label} has no carousel format`);
    const video = format === 'video';
    const requestedSec = params.durationMinutes && params.durationMinutes >= 1
        ? Math.min(600, Math.round(params.durationMinutes * 60))
        : (params.targetSeconds || (params.videoForm === 'long' ? 180 : spec.video.idealSec[0] + 10));
    const maxSec = params.videoForm === 'long' || (params.durationMinutes && params.durationMinutes > 1) ? 600 : spec.video.maxSec;
    const target = Math.min(maxSec, Math.max(15, requestedSec));
    const slideTarget = params.slideCount ? Math.min(15, Math.max(3, Math.round(params.slideCount))) : null;
    const maxChars = params.maxTextChars ? Math.min(spec.captionMaxChars, Math.max(60, Math.round(params.maxTextChars))) : null;
    const maxParagraphs = params.maxParagraphs ? Math.min(20, Math.max(1, Math.round(params.maxParagraphs))) : null;
    const maxLines = params.maxLines ? Math.min(60, Math.max(2, Math.round(params.maxLines))) : null;

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'platform_draft',
        meter: params.meter,
        maxTokens: target > 120 ? 4800 : 3200,
        schema: DraftSchema,
        system: `You are a ${spec.label} content specialist who writes like the creator talks. You write platform-native posts that earn reach, and you never invent facts.`,
        prompt: [
            params.brandContext || '(no brand profile yet: write in a plain, direct voice)',
            params.language ? buildLanguageDirective(params.language, format === 'video' ? 'video' : format === 'carousel' ? 'carousel' : 'textPost') : '',
            '',
            skillRegistry.buildSkillDirectives({
                platform: params.platform,
                format: format === 'video' ? 'reel' : format,
                compact: true,
            }).promptBlock,
            '',
            `${spec.label} rules:`,
            ...spec.playbook.map((r) => `- ${r}`),
            `Signals ${spec.label} rewards: ${spec.rewardedSignals.join(', ')}.`,
            '',
            `Format: ${format}${video && params.videoForm ? ` (${params.videoForm} form)` : ''}.`,
            video ? `- hooks: 3 different spoken hooks (5-11 words, under ${spec.video.hookWindowSec} seconds). scriptBeats: the rest of the script, one sentence or short pair per beat, paced to total about ${target} seconds (~${Math.round(target / 60 * 10) / 10} minutes) at ${spec.video.wpm} words per minute. loopLine: a closing line that echoes the hook. onScreenHook: 6 words or fewer.` : '',
            format === 'carousel' ? `- hooks: 3 cover headlines. slides: EXACTLY ${slideTarget ?? `${spec.carousel!.idealSlides[0]}-${spec.carousel!.idealSlides[1]}`} slides AFTER the cover, one idea each, the last one a single ask. ${spec.carousel!.note}` : '',
            format === 'text' ? `- hooks: 3 different opening lines. caption: the full post starting with your best opening line. Break into short 1-2 line scannable paragraphs and include 1-3 tasteful contextual emojis where natural so readers stop and engage.${maxChars ? ` Keep total post under ${maxChars} characters.` : ''}${maxParagraphs ? ` Use at most ${maxParagraphs} short paragraphs.` : ''}${maxLines ? ` Use at most ${maxLines} lines.` : ''}` : '',
            params.platform === 'youtube' ? '- title: under 60 characters, keyword first.' : '',
            `- caption: the ${video || format === 'carousel' ? 'caption/description that goes with it' : 'post'}, no hashtags inside. cta: the one ask. hashtags: at most ${spec.hashtagMax}, niche-specific.`,
            params.keywords?.length ? `Search keywords to work in early: ${params.keywords.join(', ')}` : '',
            params.forbiddenWords?.length ? `Never use: ${params.forbiddenWords.join(', ')}` : '',
            'NEVER invent numbers, money amounts, percentages, client results or personal stories. Use only facts in the idea or the brand context.',
            '',
            'Proven hook shapes (use the shape, not example wording):',
            formulaCatalogue(),
            '',
            `Idea: ${idea}`,
            '',
            'Return JSON only: {"hooks":[],"onScreenHook":"","title":"","scriptBeats":[],"loopLine":"","slides":[{"headline":"","body":""}],"caption":"","cta":"","hashtags":[]}',
        ].filter((l) => l !== '').join('\n'),
        check: (d) => {
            const problems: string[] = [];
            if (video && d.scriptBeats.length < 3) problems.push('video format needs at least 3 scriptBeats');
            if (format === 'carousel' && d.slides.length < 3) problems.push('carousel format needs at least 3 slides');
            return problems;
        },
    });

    const hookOptions = video ? {} : { spoken: false, maxWords: spec.openingLineMaxWords };
    const hooks = HookScorer.rank(value.hooks.map(tidy), hookOptions);
    const winningHook = hooks[0].hook;
    const caption = tidy(value.caption);
    const hashtags = value.hashtags.map((t) => (t.startsWith('#') ? t : `#${t}`)).slice(0, spec.hashtagMax);
    const copyLint = PlatformCopyLinter.analyze(params.platform, hashtags.length ? `${caption}\n\n${hashtags.join(' ')}` : caption, { targetKeywords: params.keywords });
    const script = video
        ? buildTimedBeats({ hook: winningHook, body: value.scriptBeats.map((b) => ({ beat: tidy(b) })), retentionLoop: tidy(value.loopLine), cta: tidy(value.cta) }, { onScreenHook: value.onScreenHook, platform: params.platform })
        : undefined;
    const allText = [winningHook, ...value.scriptBeats, value.loopLine, ...value.slides.map((s) => `${s.headline} ${s.body}`), caption, value.cta].join('\n');
    return {
        platform: params.platform,
        format,
        hooks,
        winningHook,
        onScreenHook: tidy(value.onScreenHook),
        ...(params.platform === 'youtube' && value.title ? { title: value.title, titleLint: PlatformCopyLinter.lintYoutubeTitle(value.title, params.keywords?.[0]) } : {}),
        ...(script ? { script } : {}),
        slides: value.slides.map((s) => ({ headline: tidy(s.headline), body: tidy(s.body) })),
        caption,
        cta: tidy(value.cta),
        hashtags,
        copyLint,
        voice: TextHumanizer.detect(allText),

        unverifiedFigures: inventedFigures(allText, `${idea}\n${params.brandContext}`),
    };
}

// ---------------------------------------------------------------- repurpose

export const ASSET_TYPES = ['claim', 'number', 'story', 'mechanism', 'mistake', 'quotable_line'] as const;

const RepurposeSchema = z.object({
    assets: z.array(z.object({
        type: z.enum(ASSET_TYPES),
        /** Verbatim sentence(s) from the source this asset is built on. */
        sourceQuote: z.string().trim().min(8).max(600),
        angle: z.string().trim().min(1).max(300),
        format: z.enum(DRAFT_FORMATS),
        hook: z.string().trim().min(3).max(220),
    })).min(1).max(12),
});

export interface RepurposedAsset {
    type: (typeof ASSET_TYPES)[number];
    sourceQuote: string;
    angle: string;
    format: DraftFormat;
    hook: HookEvaluation;
}

const squash = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

export async function runRepurposeAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    sourceText: string;
    brandContext: string;
    meter?: UsageMeter;
}): Promise<{ assets: RepurposedAsset[]; dropped: number }> {
    const source = (params.sourceText || '').trim();
    if (source.split(/\s+/).length < 60) throw new AutopilotError('INVALID_INPUT', 'Paste at least a few paragraphs (60+ words) to repurpose');
    if (source.length > 30000) throw new AutopilotError('INVALID_INPUT', 'Source text must be at most 30,000 characters');
    const spec = PLATFORM_CRAFT[params.platform];
    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'repurpose',
        meter: params.meter,
        maxTokens: 3500,
        schema: RepurposeSchema,
        system: 'You are a content strategist who mines long-form material for standalone short posts. You only use what the source actually says.',
        prompt: [
            params.brandContext,
            '',
            `Find up to 10 standalone ${spec.label} post ideas in the source below.`,
            `- type: one of ${ASSET_TYPES.join(', ')}.`,
            '- sourceQuote: copy the exact sentence(s) from the source the idea rests on, character for character.',
            '- angle: one sentence on what the post argues or shows.',
            `- format: one of ${DRAFT_FORMATS.join(', ')}${spec.carousel ? '' : ' (this platform has no carousel; do not use it)'}.`,
            '- hook: the opening line for that post. Use only facts from the sourceQuote.',
            'Skip anything that needs facts the source does not contain.',
            '',
            'SOURCE:',
            source,
            '',
            'Return JSON only: {"assets":[{"type":"claim","sourceQuote":"","angle":"","format":"video","hook":""}]}',
        ].join('\n'),
    });
    const haystack = squash(source);
    const assets: RepurposedAsset[] = [];
    let dropped = 0;
    for (const a of value.assets) {
        // Keep only assets whose quote is really in the source and whose hook adds no new figures.
        if (!haystack.includes(squash(a.sourceQuote)) || inventedFigures(a.hook, source).length || (a.format === 'carousel' && !spec.carousel)) { dropped += 1; continue; }
        assets.push({
            type: a.type, sourceQuote: a.sourceQuote, angle: a.angle, format: a.format,
            hook: HookScorer.score(a.hook, a.format === 'video' ? {} : { spoken: false, maxWords: spec.openingLineMaxWords }),
        });
    }
    return { assets, dropped };
}

// ---------------------------------------------------------------- hook improver

const HookImproveSchema = z.object({
    improvedHooks: z.array(z.string().trim().min(3).max(240)).min(2).max(5),
    whatChanged: z.array(z.string().trim().min(3).max(220)).min(1).max(4),
});

export interface HookImprovementResult {
    before: HookEvaluation;
    after: HookEvaluation;
    alternatives: HookEvaluation[];
    whatChanged: string[];
    delta: number;
}

export async function runHookImproveAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    hook: string;
    spoken?: boolean;
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<HookImprovementResult> {
    const rawHook = (params.hook || '').trim();
    if (rawHook.length < 3) throw new AutopilotError('INVALID_INPUT', 'Type a hook to improve first');
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const spoken = params.spoken !== false;
    const hookOpts = spoken ? {} : { spoken: false, maxWords: spec.openingLineMaxWords };
    const before = HookScorer.score(rawHook, hookOpts);

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'hook_improver',
        meter: params.meter,
        maxTokens: 1200,
        schema: HookImproveSchema,
        system: `You rewrite opening hooks for ${spec.label} to maximize scroll-stop curiosity, specificity, stakes, and front-loaded payoff without inventing fake claims.`,
        prompt: [
            params.brandContext || '',
            `Platform: ${spec.label} (${spoken ? 'spoken in under 3s, 5-11 words' : `written opening line, max ${spec.openingLineMaxWords} words`}).`,
            `Original hook (score ${before.totalScore}/100): "${rawHook}"`,
            before.recommendations.length ? `Weaknesses detected: ${before.recommendations.join('; ')}` : '',
            'Proven hook formulas:',
            formulaCatalogue(),
            'Write 3 stronger alternatives keeping the same core truth and adding zero invented statistics.',
            'Return JSON only: {"improvedHooks":["..."],"whatChanged":["..."]}',
        ].filter(Boolean).join('\n'),
    });

    const ranked = HookScorer.rank(value.improvedHooks.map(tidy), hookOpts);
    const after = ranked[0];
    return {
        before,
        after,
        alternatives: ranked.slice(1),
        whatChanged: value.whatChanged,
        delta: after.totalScore - before.totalScore,
    };
}

// ---------------------------------------------------------------- discover ideas (repurpose + web search)

export const DISCOVER_FORMATS = ['short_video', 'long_video', 'carousel', 'text'] as const;
export type DiscoverIdeaFormat = (typeof DISCOVER_FORMATS)[number];

const DiscoverIdeasSchema = z.object({
    ideas: z.array(z.object({
        title: z.string().trim().min(3).max(140),
        angle: z.string().trim().min(5).max(320),
        hook: z.string().trim().min(3).max(220),
        summary: z.string().trim().min(5).max(500),
        recommendedFormats: z.array(z.enum(DISCOVER_FORMATS)).min(1).max(4),
        sourceQuote: z.string().trim().max(400).default(''),
        sourceUrl: z.string().trim().max(500).default(''),
    })).min(2).max(8),
});

export interface DiscoveredIdea {
    id: string;
    title: string;
    angle: string;
    hook: string;
    summary: string;
    recommendedFormats: DiscoverIdeaFormat[];
    sourceQuote: string;
    sourceUrl: string;
}

export async function runDiscoverIdeasAgent(params: {
    llm: AutopilotLLM;
    input: string;
    webResults?: Array<{ title: string; url: string; snippet: string }>;
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<{ ideas: DiscoveredIdea[] }> {
    const input = (params.input || '').trim();
    if (input.length < 8) throw new AutopilotError('INVALID_INPUT', 'Enter a topic, research note, launch update, or source text');
    const webBlock = (params.webResults || [])
        .slice(0, 8)
        .map((r, i) => `[${i + 1}] ${r.title} (${r.url})\n${r.snippet}`)
        .join('\n\n');

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'discover_ideas',
        meter: params.meter,
        maxTokens: 3200,
        schema: DiscoverIdeasSchema,
        system: 'You are an editorial strategist who turns news, launches, research, or long-form text into concrete social content ideas across short video, long video, carousel, and text post formats.',
        prompt: [
            params.brandContext || '',
            `INPUT TOPIC / SOURCE:\n${input.slice(0, 20000)}`,
            webBlock ? `\nLIVE WEB SEARCH CONTEXT:\n${webBlock}` : '',
            '',
            'Propose 4 to 6 distinct, high-potential content ideas grounded in the input and web context.',
            'For each idea provide: title, angle (why it matters now), hook (strong scroll-stopping opener), summary (what to cover), recommendedFormats (subset of short_video, long_video, carousel, text), sourceQuote (if applicable), and sourceUrl (if from web context).',
            'Return JSON only: {"ideas":[{"title":"","angle":"","hook":"","summary":"","recommendedFormats":["short_video","text"],"sourceQuote":"","sourceUrl":""}]}',
        ].filter(Boolean).join('\n\n'),
    });

    return {
        ideas: value.ideas.map((it, idx) => ({
            id: `idea_${idx + 1}`,
            title: tidy(it.title),
            angle: tidy(it.angle),
            hook: tidy(it.hook),
            summary: tidy(it.summary),
            recommendedFormats: it.recommendedFormats,
            sourceQuote: it.sourceQuote,
            sourceUrl: it.sourceUrl,
        })),
    };
}

// ---------------------------------------------------------------- caption / copy improver

const CaptionImproveSchema = z.object({
    improvedCaption: z.string().trim().min(10).max(5000),
    cta: z.string().trim().max(240).default(''),
    hashtags: z.array(z.string().trim().min(2).max(60)).max(8).default([]),
    whatChanged: z.array(z.string().trim().min(3).max(220)).min(1).max(5),
});

export interface CaptionImprovementResult {
    before: CopyLintResult;
    after: CopyLintResult;
    improvedCaption: string;
    cta: string;
    hashtags: string[];
    whatChanged: string[];
    delta: number;
}

export async function runCaptionImproveAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    caption: string;
    keywords?: string[];
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<CaptionImprovementResult> {
    const rawCaption = (params.caption || '').trim();
    if (rawCaption.length < 10) throw new AutopilotError('INVALID_INPUT', 'Paste at least a short caption to improve');
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const keywords = (params.keywords || []).map((k) => k.trim()).filter(Boolean).slice(0, 8);
    const before = PlatformCopyLinter.analyze(params.platform, rawCaption, { targetKeywords: keywords });

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'caption_improver',
        meter: params.meter,
        maxTokens: 1800,
        schema: CaptionImproveSchema,
        system: `You rewrite ${spec.label} captions so the first ${spec.foldChars} characters force a tap/hold, the structure boosts dwell/DM sends/saves, and every craft linter issue is resolved without inventing stats or fake promises.`,
        prompt: [
            params.brandContext || '',
            `Platform: ${spec.label} (feed fold: ~${spec.foldChars} chars before "${spec.foldLabel}", max hashtags: ${spec.hashtagMax}, links: ${spec.links} - ${spec.linkAdvice}).`,
            keywords.length ? `Include these search keywords naturally near the opening: ${keywords.join(', ')}` : '',
            `Current caption (score ${before.score}/100):\n${rawCaption}`,
            before.recommendations.length ? `Issues to fix:\n- ${before.recommendations.join('\n- ')}` : 'Polish hook punch, spacing, and one clear ask.',
            'Rules: Zero generic greetings ("Hey guys"), zero AI cliché words, at most 1 clear ask, include up to the allowed niche hashtags inside improvedCaption (never filler tags like #viral #fyp #instagood), crisp mobile paragraph spacing.',
            'Return JSON only: {"improvedCaption":"...","cta":"...","hashtags":["#niche"],"whatChanged":["..."]}',
        ].filter(Boolean).join('\n\n'),
    });

    const improvedCaption = tidy(value.improvedCaption);
    const after = PlatformCopyLinter.analyze(params.platform, improvedCaption, { targetKeywords: keywords });
    return {
        before,
        after,
        improvedCaption,
        cta: tidy(value.cta),
        hashtags: value.hashtags.slice(0, spec.hashtagMax),
        whatChanged: value.whatChanged.map(tidy),
        delta: after.score - before.score,
    };
}

// ---------------------------------------------------------------- script / beat-sheet improver

const ScriptImproveSchema = z.object({
    improvedScript: z.string().trim().min(15).max(8000),
    hookLine: z.string().trim().min(3).max(220).default(''),
    loopLine: z.string().trim().max(220).default(''),
    whatChanged: z.array(z.string().trim().min(3).max(220)).min(1).max(5),
});

export interface ScriptImprovementResult {
    before: BeatSheetAnalysis;
    after: BeatSheetAnalysis;
    beforeHook: HookEvaluation;
    afterHook: HookEvaluation;
    beforeScore: number;
    afterScore: number;
    improvedScript: string;
    hookLine: string;
    loopLine: string;
    whatChanged: string[];
    delta: number;
}

const scoreBeatSheetComposite = (beat: BeatSheetAnalysis, hookEval: HookEvaluation): number => {
    const beatScore = Math.max(0, Math.min(100, 100 - beat.flags.length * 14 + (beat.loopDetected ? 6 : 0)));
    return Math.round(0.42 * hookEval.totalScore + 0.58 * beatScore);
};

export async function runScriptImproveAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    script: string;
    targetSeconds?: number;
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<ScriptImprovementResult> {
    const rawScript = (params.script || '').trim();
    if (rawScript.length < 15) throw new AutopilotError('INVALID_INPUT', 'Paste at least 2 spoken lines to improve');
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const targetSec = params.targetSeconds && params.targetSeconds >= 10 && params.targetSeconds <= 600
        ? Math.round(params.targetSeconds)
        : undefined;

    const before = BeatSheetLinter.analyze(rawScript, { wpm: spec.video.wpm, targetSeconds: targetSec });
    const firstBefore = before.beats[0]?.text || rawScript.split(/\r?\n/)[0] || rawScript;
    const beforeHook = HookScorer.score(firstBefore, {});
    const beforeScore = scoreBeatSheetComposite(before, beforeHook);

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'script_improver',
        meter: params.meter,
        maxTokens: 2400,
        schema: ScriptImproveSchema,
        system: `You tighten spoken video scripts for ${spec.label} (${spec.video.wpm} WPM) so the spoken hook lands inside ${spec.video.hookWindowSec}s, beats cut every <=4s with concrete specifics, and the ending loops smoothly back to the opener without inventing facts.`,
        prompt: [
            params.brandContext || '',
            `Platform: ${spec.label}. Target pacing: ${spec.video.wpm} WPM${targetSec ? `, target runtime ~${targetSec}s` : ''}.`,
            `Current script (composite score ${beforeScore}/100, hook ${before.hookDurationSec.toFixed(1)}s, total ${before.totalSeconds.toFixed(1)}s, loop=${before.loopDetected}):\n${rawScript}`,
            before.flags.length ? `Pacing / retention issues:\n- ${before.flags.join('\n- ')}` : '',
            beforeHook.recommendations.length ? `Hook weaknesses:\n- ${beforeHook.recommendations.join('\n- ')}` : '',
            'Format improvedScript with one crisp spoken beat per newline (each line 4-11 words so it lands under 4s). Line 1 is the spoken hook (<=8 words, zero greeting). The final line must repeat at least one key content word (>3 letters) from Line 1 to create a seamless loop.',
            'Return JSON only: {"improvedScript":"line 1\\nline 2\\n...","hookLine":"...","loopLine":"...","whatChanged":["..."]}',
        ].filter(Boolean).join('\n\n'),
    });

    const improvedScript = value.improvedScript
        .split(/\r?\n/)
        .map((l) => tidy(l))
        .filter(Boolean)
        .join('\n');
    const after = BeatSheetLinter.analyze(improvedScript, { wpm: spec.video.wpm, targetSeconds: targetSec });
    const firstAfter = after.beats[0]?.text || tidy(value.hookLine) || improvedScript.split(/\r?\n/)[0];
    const afterHook = HookScorer.score(firstAfter, {});
    const afterScore = scoreBeatSheetComposite(after, afterHook);

    return {
        before,
        after,
        beforeHook,
        afterHook,
        beforeScore,
        afterScore,
        improvedScript,
        hookLine: tidy(value.hookLine || firstAfter),
        loopLine: tidy(value.loopLine || after.beats[after.beats.length - 1]?.text || ''),
        whatChanged: value.whatChanged.map(tidy),
        delta: afterScore - beforeScore,
    };
}

// ---------------------------------------------------------------- deep AI humanizer rewrite

const HumanizeRewriteSchema = z.object({
    improvedText: z.string().trim().min(10).max(12000),
    whatChanged: z.array(z.string().trim().min(3).max(220)).min(1).max(5),
});

export interface HumanizeRewriteResult {
    before: AiDetectionReport;
    after: AiDetectionReport;
    cleaned: HumanizerResult;
    improvedText: string;
    removedSlop: string[];
    whatChanged: string[];
    delta: number;
}

export async function runHumanizeRewriteAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    text: string;
    tone?: string;
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<HumanizeRewriteResult> {
    const rawText = (params.text || '').trim();
    if (rawText.length < 15) throw new AutopilotError('INVALID_INPUT', 'Paste at least a sentence or two to humanize');
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const before = TextHumanizer.detect(rawText);
    const removedSlop = TextHumanizer.findSlop(rawText);

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'humanizer_rewrite',
        meter: params.meter,
        maxTokens: 2400,
        schema: HumanizeRewriteSchema,
        system: `You rewrite stiff or AI-sounding ${spec.label} writing into natural, high-burstiness human prose. Keep every factual claim accurate and inject zero generic AI templates.`,
        prompt: [
            params.brandContext || '',
            params.tone ? `Desired voice: ${params.tone}` : '',
            `Current draft (human score ${before.overallScore}/100, verdict ${before.verdict}, burstiness CV=${before.burstiness?.coefficientOfVariation ?? 0}):\n${rawText}`,
            before.recommendations.length ? `AI tells detected:\n- ${before.recommendations.join('\n- ')}` : '',
            removedSlop.length ? `Stock AI words/phrases to eliminate completely: ${removedSlop.join(', ')}` : '',
            'Rewrite rules:',
            '1. Vary sentence lengths sharply (mix short 3-5 word punch lines with longer concrete sentences so burstiness is natural).',
            '2. Use everyday contractions ("don\'t", "it\'s", "you\'ll") and direct first/second person voice ("I", "you") where fitting.',
            '3. ZERO em-dashes (—), ZERO "It\'s not X, it\'s Y" setups, ZERO Rule-of-Three adjective triads, ZERO Hallmark essay wrap-ups ("in conclusion", "ultimately").',
            '4. Keep concrete specifics/numbers intact.',
            'Return JSON only: {"improvedText":"...","whatChanged":["..."]}',
        ].filter(Boolean).join('\n\n'),
    });

    const cleaned = TextHumanizer.humanize(value.improvedText);
    const after = TextHumanizer.detect(cleaned.cleanedText);
    return {
        before,
        after,
        cleaned,
        improvedText: cleaned.cleanedText,
        removedSlop,
        whatChanged: value.whatChanged.map(tidy),
        delta: after.overallScore - before.overallScore,
    };
}

// ---------------------------------------------------------------- reaction-informed rewriter

const ReactionImproveSchema = z.object({
    improvedText: z.string().trim().min(5).max(8000),
    whatChanged: z.array(z.string().trim().min(3).max(220)).min(1).max(5),
});

export interface ReactionImprovementResult {
    kind: CheckKind;
    platform: CraftPlatform;
    beforeCraft: CraftSignals;
    beforeScore: number;
    after: ReactionReport;
    afterScore: number;
    improvedText: string;
    whatChanged: string[];
    delta: number;
}

export async function runReactionImproveAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    kind: CheckKind;
    text: string;
    brand: { promptContext: string; audience: string };
    history: OwnHookOutcome[];
    format?: string;
    confusions?: string[];
    meter?: UsageMeter;
}): Promise<ReactionImprovementResult> {
    const rawText = (params.text || '').trim();
    if (!CHECK_KINDS.includes(params.kind)) throw new AutopilotError('INVALID_INPUT', '"kind" must be hook, caption or script');
    if (rawText.length < 4) throw new AutopilotError('INVALID_INPUT', 'Enter text to improve first');
    const spec = PLATFORM_CRAFT[params.platform];
    const beforeCraft = craftSignals(params.kind, params.platform, rawText);
    const beforeScore = beforeCraft.score;

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'reaction_improver',
        meter: params.meter,
        maxTokens: 2000,
        schema: ReactionImproveSchema,
        system: `You upgrade ${params.kind} drafts for ${spec.label} so real skeptical readers stop scrolling, understand the promise immediately, and feel compelled to save, reply, or share.`,
        prompt: [
            params.brand.promptContext || '',
            params.brand.audience ? `Target audience: ${params.brand.audience}` : '',
            `Current ${params.kind} (craft score ${beforeScore}/100, hook ${beforeCraft.hook.score}/100):\n${rawText}`,
            beforeCraft.hook.recommendations.length ? `Opening hook issues: ${beforeCraft.hook.recommendations.join('; ')}` : '',
            beforeCraft.lintFails.length ? `Platform copy fails: ${beforeCraft.lintFails.join('; ')}` : '',
            params.confusions?.length ? `Audience confusion points to clarify:\n- ${params.confusions.join('\n- ')}` : '',
            'Rewrite to eliminate confusion, front-load specific stakes in the first line, keep a natural human voice, and earn a clear save/reply/share response without fake numbers.',
            'Return JSON only: {"improvedText":"...","whatChanged":["..."]}',
        ].filter(Boolean).join('\n\n'),
    });

    const improvedText = tidy(value.improvedText);
    const after = await simulateReaction({
        llm: params.llm,
        meter: params.meter,
        platform: params.platform,
        kind: params.kind,
        text: improvedText,
        brand: params.brand,
        history: params.history,
        format: params.format,
    });
    const afterScore = after.craft.score;
    return {
        kind: params.kind,
        platform: params.platform,
        beforeCraft,
        beforeScore,
        after,
        afterScore,
        improvedText,
        whatChanged: value.whatChanged.map(tidy),
        delta: afterScore - beforeScore,
    };
}

// ---------------------------------------------------------------- profile bio & positioning improver

const ProfileImproveSchema = z.object({
    improvedDisplayName: z.string().trim().min(1).max(120),
    improvedBio: z.string().trim().min(8).max(1200),
    improvedCta: z.string().trim().max(180).default(''),
    whatChanged: z.array(z.string().trim().min(3).max(220)).min(1).max(5),
});

export interface ProfileImprovementResult {
    before: ProfileAuditReport;
    after: ProfileAuditReport;
    improvedDisplayName: string;
    improvedBio: string;
    improvedCta: string;
    whatChanged: string[];
    delta: number;
}

export async function runProfileImproveAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    profile: PlatformProfileInput;
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<ProfileImprovementResult> {
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const before = auditPlatformProfile(params.platform, params.profile);
    const gaps = (before.items || []).filter((r) => r.status !== 'FULL').map((r) => `${r.name}: ${r.feedback}`);

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'profile_improver',
        meter: params.meter,
        maxTokens: 1600,
        schema: ProfileImproveSchema,
        system: `You optimize ${spec.label} creator profiles for profile-visit-to-follow conversion, searchability, clear outcome framing, and social proof without inventing fake credentials or stats.`,
        prompt: [
            params.brandContext || '',
            `Platform: ${spec.label}`,
            `Handle: ${params.profile.handle}`,
            params.profile.displayName ? `Current display name: ${params.profile.displayName}` : '',
            params.profile.bio ? `Current bio / headline (${params.profile.bio.length} chars):\n${params.profile.bio}` : 'Current bio is empty.',
            params.profile.keyword ? `Search keyword to rank for: ${params.profile.keyword}` : '',
            `Current profile score: ${before.totalScore}/100 (Grade ${before.grade})`,
            gaps.length ? `Rubric items to fix:\n- ${gaps.join('\n- ')}` : '',
            params.platform === 'instagram'
                ? 'Instagram rules: Bio must be <= 150 characters total, displayName <= 30 chars, name who you help + outcome + proof (only what is known) + 1 crisp CTA.'
                : params.platform === 'linkedin'
                    ? 'LinkedIn rules: Headline <= 220 chars ("I help [who] [outcome] | [proof/niche]"); clear keyword match.'
                    : 'Lead with who this channel/page helps, specific outcome, upload cadence or niche keyword, and one next step.',
            'Return JSON only: {"improvedDisplayName":"...","improvedBio":"...","improvedCta":"...","whatChanged":["..."]}',
        ].filter(Boolean).join('\n\n'),
    });

    const improvedDisplayName = tidy(value.improvedDisplayName);
    const improvedBio = params.platform === 'instagram'
        ? tidy(value.improvedBio).slice(0, 150)
        : params.platform === 'linkedin'
            ? tidy(value.improvedBio).slice(0, 220)
            : tidy(value.improvedBio);
    const after = auditPlatformProfile(params.platform, {
        ...params.profile,
        displayName: improvedDisplayName,
        bio: improvedBio,
    });
    return {
        before,
        after,
        improvedDisplayName,
        improvedBio,
        improvedCta: tidy(value.improvedCta),
        whatChanged: value.whatChanged.map(tidy),
        delta: after.totalScore - before.totalScore,
    };
}

// ---------------------------------------------------------------- post audit next-moves strategist

const PostNextMovesSchema = z.object({
    verdict: z.enum(['double_down', 'fix_hook', 'broaden_topic', 'sharpen_cta', 'iterate']),
    diagnosis: z.string().trim().min(10).max(500),
    followUpHook: z.string().trim().min(4).max(220),
    followUpFormat: z.enum(DRAFT_FORMATS),
    followUpBrief: z.string().trim().min(10).max(800),
    captionAngle: z.string().trim().min(6).max(400),
    actionItems: z.array(z.string().trim().min(4).max(220)).min(2).max(5),
});

export interface PostNextMovesResult {
    verdict: z.infer<typeof PostNextMovesSchema>['verdict'];
    diagnosis: string;
    followUpHook: HookEvaluation;
    followUpFormat: DraftFormat;
    followUpBrief: string;
    captionAngle: string;
    actionItems: string[];
}

export async function runPostNextMovesAgent(params: {
    llm: AutopilotLLM;
    platform: CraftPlatform;
    metricsSummary: string;
    findings: string[];
    topic?: string;
    caption?: string;
    hook?: string;
    brandContext?: string;
    meter?: UsageMeter;
}): Promise<PostNextMovesResult> {
    const spec = PLATFORM_CRAFT[params.platform];
    if (!spec) throw new AutopilotError('INVALID_INPUT', `Unsupported platform: ${params.platform}`);
    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'post_next_moves',
        meter: params.meter,
        maxTokens: 1600,
        schema: PostNextMovesSchema,
        system: `You turn real post metrics on ${spec.label} into one concrete, high-leverage next post or fix without inventing analytics numbers.`,
        prompt: [
            params.brandContext || '',
            `Platform: ${spec.label}. Key rewarded signals: ${spec.rewardedSignals.join(', ')}.`,
            `Observed post metrics: ${params.metricsSummary}`,
            params.findings.length ? `Diagnostic findings:\n- ${params.findings.join('\n- ')}` : '',
            params.topic ? `Topic / title: ${params.topic}` : '',
            params.hook ? `Original hook: ${params.hook}` : '',
            params.caption ? `Original caption excerpt: ${params.caption.slice(0, 500)}` : '',
            `Pick the single highest-ROI follow-up format (${DRAFT_FORMATS.join(', ')}) and write a strong new opening hook, a concrete follow-up brief ready to draft or turn into a 2D video, a caption angle, and 2-4 crisp action steps.`,
            'Return JSON only: {"verdict":"fix_hook","diagnosis":"...","followUpHook":"...","followUpFormat":"video","followUpBrief":"...","captionAngle":"...","actionItems":["..."]}',
        ].filter(Boolean).join('\n\n'),
    });

    const hookEval = HookScorer.score(
        tidy(value.followUpHook),
        value.followUpFormat === 'video' ? {} : { spoken: false, maxWords: spec.openingLineMaxWords },
    );
    return {
        verdict: value.verdict,
        diagnosis: tidy(value.diagnosis),
        followUpHook: hookEval,
        followUpFormat: value.followUpFormat === 'carousel' && !spec.carousel ? 'text' : value.followUpFormat,
        followUpBrief: tidy(value.followUpBrief),
        captionAngle: tidy(value.captionAngle),
        actionItems: value.actionItems.map(tidy),
    };
}

// ---------------------------------------------------------------- guided Identity multi-day calendar planner

export const IDENTITY_OUTPUT_TYPES = ['short_video', 'long_video', 'carousel', 'text', 'calendar_plan'] as const;
export type IdentityOutputType = (typeof IDENTITY_OUTPUT_TYPES)[number];

const IdentityCalendarPieceSchema = z.object({
    dayOffset: z.coerce.number().int().min(0).max(60),
    platform: z.enum(['instagram', 'linkedin', 'youtube', 'facebook', 'tiktok']),
    format: z.enum(['reel', 'carousel', 'text']),
    pillar: z.string().trim().min(2).max(80),
    headline: z.string().trim().min(3).max(160),
    hook: z.string().trim().min(3).max(220),
    onScreenHook: z.string().trim().max(100).default(''),
    scriptBeats: z.array(z.string().trim().min(2).max(320)).max(20).default([]),
    loopLine: z.string().trim().max(220).default(''),
    slides: z.array(z.object({ headline: z.string().trim().min(1).max(120), body: z.string().trim().max(360).default('') })).max(15).default([]),
    caption: z.string().trim().min(5).max(3000),
    cta: z.string().trim().min(2).max(200),
    hashtags: z.array(z.string().trim().min(2).max(60)).max(8).default([]),
    newsSourceTitle: z.string().trim().max(200).default(''),
    newsSourceUrl: z.string().trim().max(500).default(''),
});

export interface IdentityCalendarPieceOutput {
    dayOffset: number;
    platform: CraftPlatform;
    format: 'reel' | 'carousel' | 'text';
    contentType: 'Reel' | 'Carousel' | 'Text Post';
    pillar: string;
    headline: string;
    hook: string;
    hookScore: number;
    onScreenHook: string;
    scriptBeats: string[];
    loopLine: string;
    slides: { headline: string; body: string }[];
    caption: string;
    cta: string;
    hashtags: string[];
    newsSourceTitle: string;
    newsSourceUrl: string;
}

export async function runIdentityCalendarAgent(params: {
    llm: AutopilotLLM;
    brandContext: string;
    days: number;
    platforms: CraftPlatform[];
    topic?: string;
    autonomous?: boolean;
    newsBlock?: string;
    contentMix?: { reels?: number; carousels?: number; text?: number };
    forbiddenWords?: string[];
    language?: ContentLanguageSpec;
    meter?: UsageMeter;
}): Promise<{ pieces: IdentityCalendarPieceOutput[] }> {
    const days = Math.min(31, Math.max(1, Math.round(params.days || 7)));
    const plats: CraftPlatform[] = params.platforms.length ? params.platforms : ['instagram'];
    const mix = params.contentMix || {};
    const banned = (params.forbiddenWords || []).filter(Boolean);
    const Schema = z.object({
        pieces: z.array(IdentityCalendarPieceSchema).min(1).max(days + 2),
    });

    const allowedFormatGuide = plats.map((p) => {
        const spec = PLATFORM_CRAFT[p];
        const fmts = ['reel', ...(spec?.carousel ? ['carousel'] : []), ...(p === 'linkedin' || p === 'facebook' ? ['text'] : [])];
        return `${p}: [${fmts.join(', ')}] (max ${spec?.hashtagMax ?? 3} hashtags)`;
    }).join('; ');

    const { value } = await runJsonAgent({
        llm: params.llm,
        role: 'identity_calendar',
        meter: params.meter,
        maxTokens: days > 14 ? 7500 : 4800,
        schema: Schema,
        system: 'You are an executive social media strategist building a diverse, timely, execution-ready multi-day content calendar grounded strictly in the creator brand identity and live current news.',
        prompt: [
            params.brandContext || '(plain creator voice)',
            params.language
                ? [
                      buildLanguageDirective(params.language, 'video'),
                      buildLanguageDirective(params.language, 'carousel'),
                      buildLanguageDirective(params.language, 'textPost'),
                  ]
                      .filter(Boolean)
                      .join('\n')
                : '',
            params.autonomous !== false
                ? 'Mode: AUTONOMOUS LATEST-NEWS PLANNER — align pieces with timely current trends, breakthroughs, and live questions in this brand identity niche.'
                : `Focus Topic: ${(params.topic || '').trim()}`,
            params.newsBlock ? `\nLIVE INDUSTRY NEWS & UPDATES:\n${params.newsBlock}` : '',
            `Plan exactly ${days} daily pieces (dayOffset 0 through ${days - 1}).`,
            `Allowed platforms & formats: ${allowedFormatGuide}`,
            (mix.reels || mix.carousels || mix.text)
                ? `Preferred weekly ratio: ~${mix.reels ?? 3} reels, ~${mix.carousels ?? 2} carousels, ~${mix.text ?? 2} text posts.`
                : 'Rotate formats naturally across reel, carousel (if platform supports it), and text (if LinkedIn/Facebook is included).',
            banned.length ? `Forbidden words (NEVER use): ${banned.join(', ')}` : '',
            'Rules:',
            '- For format="reel": provide 4-8 crisp spoken scriptBeats + loopLine echoing hook + short onScreenHook.',
            '- For format="carousel": provide 5-8 slides [{headline, body}].',
            '- For format="text": provide strong above-the-fold caption + concrete CTA.',
            '- Never invent statistics or fake client outcomes.',
            'Return JSON only: {"pieces":[{"dayOffset":0,"platform":"instagram","format":"reel","pillar":"...","headline":"...","hook":"...","onScreenHook":"...","scriptBeats":["..."],"loopLine":"...","slides":[],"caption":"...","cta":"...","hashtags":["#niche"],"newsSourceTitle":"","newsSourceUrl":""}]}',
        ].filter(Boolean).join('\n\n'),
    });

    const filtered: IdentityCalendarPieceOutput[] = [];
    for (let i = 0; i < value.pieces.length && filtered.length < days; i++) {
        const raw = value.pieces[i];
        const plat = plats.includes(raw.platform as CraftPlatform) ? (raw.platform as CraftPlatform) : plats[i % plats.length];
        let fmt = raw.format;
        if (fmt === 'carousel' && !PLATFORM_CRAFT[plat]?.carousel) fmt = 'reel';
        if (fmt === 'text' && (plat === 'instagram' || plat === 'youtube')) fmt = 'reel';
        const combined = `${raw.headline} ${raw.hook} ${raw.caption}`.toLowerCase();
        if (banned.some((w) => combined.includes(w.toLowerCase()))) continue;

        const cleanHook = tidy(raw.hook);
        const hookEval = HookScorer.score(cleanHook, fmt === 'reel' ? {} : { spoken: false, maxWords: PLATFORM_CRAFT[plat]?.openingLineMaxWords ?? 16 });
        filtered.push({
            dayOffset: Number.isFinite(raw.dayOffset) ? Math.min(days - 1, Math.max(0, raw.dayOffset)) : filtered.length,
            platform: plat,
            format: fmt,
            contentType: fmt === 'reel' ? 'Reel' : fmt === 'carousel' ? 'Carousel' : 'Text Post',
            pillar: tidy(raw.pillar),
            headline: tidy(raw.headline),
            hook: cleanHook,
            hookScore: hookEval.totalScore,
            onScreenHook: tidy(raw.onScreenHook),
            scriptBeats: raw.scriptBeats.map(tidy).filter(Boolean),
            loopLine: tidy(raw.loopLine),
            slides: raw.slides.map((s) => ({ headline: tidy(s.headline), body: tidy(s.body) })),
            caption: tidy(raw.caption),
            cta: tidy(raw.cta),
            hashtags: raw.hashtags.map((h) => (h.startsWith('#') ? h : `#${h}`)).slice(0, PLATFORM_CRAFT[plat]?.hashtagMax ?? 3),
            newsSourceTitle: tidy(raw.newsSourceTitle),
            newsSourceUrl: raw.newsSourceUrl,
        });
    }
    return { pieces: filtered };
}
