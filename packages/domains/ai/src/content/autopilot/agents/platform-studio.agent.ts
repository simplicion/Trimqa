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
import { CopyLintResult, PlatformCopyLinter, splitIntoThread } from '../../craft/copy-linter';
import { buildTimedBeats, inventedFigures, TimedBeat } from '../../craft/craft-review';
import { HOOKS_DATA } from '../../craft/data/hooks.data';
import { HookEvaluation, HookScorer } from '../../craft/hook-scorer';
import { CraftPlatform, PLATFORM_CRAFT } from '../../craft/platform-specs';
import { AiDetectionReport, TextHumanizer } from '../../craft/text-humanizer';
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
            format === 'text' ? `- hooks: 3 different opening lines. caption: the full post starting with your best opening line.${maxChars ? ` Keep total post under ${maxChars} characters.` : ''}${maxParagraphs ? ` Use at most ${maxParagraphs} short paragraphs.` : ''}${maxLines ? ` Use at most ${maxLines} lines.` : ''}` : '',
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
