#!/usr/bin/env node
/**
 * Surgical Carousel Director Agent:
 * Determines executionRoute ('fast_deterministic' | 'capsule_delta' | 'agentic_custom'),
 * selects ONLY the 1-3 relevant /opt/carousel-skills/*.md paths, enforces tool overrides,
 * and emits compact Cold (~2.4 KB) or Warm Capsule Delta (~1.1 KB) prompts.
 */
import fs from 'node:fs';
import path from 'node:path';

const WORKSPACE = process.env.TRIMQA_WORKSPACE || '/workspace';
const SKILLS_DIR = process.env.CAROUSEL_SKILLS_DIR || '/opt/carousel-skills';
const REQUEST_PATH = process.env.CAROUSEL_REQUEST_JSON || path.join(WORKSPACE, 'CAROUSEL_REQUEST.json');
const PLAN_PATH = process.env.CAROUSEL_PLAN_JSON || path.join(WORKSPACE, 'CAROUSEL_PLAN.json');
const MEMORY_PATH = path.join(WORKSPACE, 'carousel', 'TEMPLATE_MEMORY.md');

export function buildCarouselDirectorPlan({
    request = {},
    plan = {},
    hasCapsule = false,
    capsuleRenderCount = 0,
} = {}) {
    const kind = String(request.kind || 'render_carousel');
    const renderTier = String(request.renderTier || request.template?.renderTier || 'pro_visual').toLowerCase();
    const overrides = request.toolOverrides && typeof request.toolOverrides === 'object' ? request.toolOverrides : {};
    const useCutouts =
        overrides.rembg_cutout === 'force_on'
            ? true
            : overrides.rembg_cutout === 'force_off'
            ? false
            : Boolean(request.useCutouts && request.template?.supportsCutouts !== false && renderTier !== 'fast');
    const useStock =
        overrides.stock_search === 'force_on'
            ? true
            : overrides.stock_search === 'force_off'
            ? false
            : request.useStockPhotos !== false;
    const usePanoramic =
        overrides.panoramic_bridge === 'force_on'
            ? true
            : overrides.panoramic_bridge === 'force_off'
            ? false
            : Boolean(request.usePanoramic && request.template?.supportsPanoramic);

    const forcePlaywrightHtml = overrides.playwright_html === 'force_on';
    const forceFastCanvas = overrides.fast_canvas === 'force_on';

    let executionRoute = 'agentic_custom';
    if (kind === 'build_template' || renderTier === 'brand_custom' || forcePlaywrightHtml) {
        executionRoute = 'agentic_custom';
    } else if (kind === 'regenerate_slide') {
        executionRoute = 'capsule_delta';
    } else if ((renderTier === 'fast' || forceFastCanvas) && overrides.fast_canvas !== 'force_off') {
        executionRoute = 'fast_deterministic';
    } else if (hasCapsule || capsuleRenderCount > 0) {
        executionRoute = 'capsule_delta';
    }

    const customSkillIds = Array.isArray(request.defaultSkillIds)
        ? request.defaultSkillIds.map((s) => String(s).trim()).filter(Boolean)
        : [];
    const userCustomSkills = [];
    const builtinSet = new Set();
    if (kind === 'regenerate_slide') {
        builtinSet.add('carousel-qa-critique');
    } else if (executionRoute === 'capsule_delta') {
        builtinSet.add('carousel-hook-psychology');
        if (useCutouts) builtinSet.add('carousel-stock-cutouts');
    } else {
        builtinSet.add('carousel-hook-psychology');
        builtinSet.add('carousel-layout-grammar');
        builtinSet.add('carousel-cta-conversion');
        if (useCutouts) builtinSet.add('carousel-stock-cutouts');
    }
    for (const s of customSkillIds) {
        if (/^carousel-/.test(s)) builtinSet.add(s);
        else if (!userCustomSkills.includes(s)) userCustomSkills.push(s);
    }

    const builtinCap = executionRoute === 'capsule_delta' ? 2 : 4;
    const mergedSkills = [
        ...userCustomSkills,
        ...Array.from(builtinSet).slice(0, builtinCap),
    ];
    const skillsToRead = mergedSkills.map((slug) =>
        /^carousel-/.test(slug) ? `${SKILLS_DIR}/${slug}.md` : `/workspace/skills/${slug}.md`,
    );

    const toolsAllowed = ['playwright_render', 'compiled_carousel_runtime'];
    if (useStock) toolsAllowed.push('stock_search');
    if (useCutouts) toolsAllowed.push('rembg_cutout');
    if (usePanoramic) toolsAllowed.push('panoramic_bridge');
    if (overrides.fast_canvas !== 'force_off' && executionRoute === 'fast_deterministic') {
        toolsAllowed.push('fast_deterministic_runtime');
    }

    const pass4Mode =
        kind === 'build_template'
            ? 'always_compare_refs'
            : executionRoute === 'fast_deterministic'
            ? 'skip'
            : 'on_qa_failure_only';

    const slides = Array.isArray(plan.slides) ? plan.slides : [];
    const directorPlan = {
        executionRoute,
        renderTier,
        kind,
        hasCapsule,
        capsuleRenderCount,
        useCutouts,
        useStock,
        usePanoramic,
        regenerateSlideIndex: Number.isInteger(request.regenerateSlideIndex) ? request.regenerateSlideIndex : null,
        skillsToRead,
        toolsAllowedForThisJob: toolsAllowed,
        pass4Mode,
        beatCount: slides.length || Number(request.slideCount || 6),
    };
    return directorPlan;
}

export function buildCarouselAgentPrompt({
    request = {},
    directorPlan = {},
    hasCapsule = false,
} = {}) {
    const kind = String(request.kind || 'render_carousel');
    const slideCount = Number(request.slideCount || 6);
    const width = Number(request.width || 1080);
    const height = Number(request.height || 1350);
    const skillsList = Array.isArray(directorPlan.skillsToRead)
        ? directorPlan.skillsToRead.map((s) => `- ${s}`).join('\n')
        : `- ${SKILLS_DIR}/carousel-hook-psychology.md`;

    if (kind === 'regenerate_slide') {
        const idx = Number(directorPlan.regenerateSlideIndex ?? 0);
        return [
            `TRIMQA SURGICAL SLIDE REVISION (Slide ${idx + 1} of ${slideCount})`,
            `Inspect /workspace/CAROUSEL_REQUEST.json (existingSlides, topicOrPrompt, stylePolicy, brand) & /workspace/assets/manifest.json.`,
            `Skills (read ONLY needed): ${skillsList.replace(/\n/g, ' ')}`,
            `Rules: Preserve all unaffected slides verbatim from existingSlides. Update ONLY slides[${idx}] per user instruction inside slides-html.json (verified file:///workspace/assets/... URLs, Contrast >=4.5:1, zero DALL-E/FLUX).`,
            `Render ONLY Slide ${idx + 1} + updated PDF: /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width ${width} --height ${height} --scale 2 --only-index ${idx}`,
        ].join('\n');
    }

    if (hasCapsule || directorPlan.executionRoute === 'capsule_delta') {
        return [
            `TRIMQA WARM CAPSULE CAROUSEL DELTA (${directorPlan.renderTier || 'pro_visual'}, Render #${Number(directorPlan.capsuleRenderCount || 1) + 1})`,
            `Workspace /workspace/carousel/ ALREADY contains proven TEMPLATE_MEMORY.md & reusable theme slots.`,
            `Read: /workspace/CAROUSEL_REQUEST.json, /workspace/CAROUSEL_PLAN.json, /workspace/carousel/TEMPLATE_MEMORY.md, /workspace/assets/manifest.json.`,
            `Selected Skills:\n${skillsList}`,
            `Rules: Keep proven visual grammar & tokens from stylePolicy + TEMPLATE_MEMORY.md; write fresh ${slideCount}-slide HTML/CSS into /workspace/carousel/slides-html.json (or compact { slotDeck } into slides-slots.json for @trimqa/carousel-runtime) using ONLY local /workspace/assets/* files (NO AI image gen). Honor brand language/tone/forbiddenWords when useBrandIdentity=true.`,
            `Run: /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width ${width} --height ${height} --scale 2`,
        ].join('\n');
    }

    return [
        `TRIMQA CAROUSEL STUDIO (${kind}, ${directorPlan.renderTier || 'pro_visual'}, ${slideCount} slides)`,
        `Read: /workspace/CAROUSEL_REQUEST.json, /workspace/CAROUSEL_PLAN.json, /workspace/assets/manifest.json${kind === 'build_template' ? ', /workspace/references/*' : ''}.`,
        `Selected Skills (on-demand only):\n${skillsList}`,
        `Rules:`,
        `1. No AI image generators. Use ONLY /workspace/assets/* files${directorPlan.useCutouts ? ', /usr/local/bin/carousel-cutout' : ''}, /usr/local/bin/carousel-crop, and compiled HTML primitives.`,
        `2. Colors follow stylePolicy (template > prompt > neutral); Brand Identity adds brand.name/handle/tone/forbiddenWords/CTAs/languageDirective only (zero project brand colors).`,
        `3. Padding >=64px, Slide 1 H1 >=58px, body >=26px, <=45 words/slide, WCAG contrast >=4.5:1, zero broken <img> URLs.`,
        kind === 'build_template'
            ? `4. Output BOTH /workspace/out/template-bundle.json (name, category, designTokensJson, htmlTemplate with {{HEADLINE}}/{{BODY}} slots, cssTemplate, sampleSlides[6]) AND /workspace/carousel/slides-html.json.`
            : `4. Output /workspace/carousel/slides-html.json with exact ${slideCount} slides${directorPlan.usePanoramic ? ' + panoramicSpreads' : ''}.`,
        `5. Render & QA: /usr/local/bin/render-carousel-deck --input /workspace/carousel/slides-html.json --out /workspace/out --width ${width} --height ${height} --scale 2`,
    ].join('\n');
}

function main() {
    const mode = process.argv[2] || '--plan';
    const request = fs.existsSync(REQUEST_PATH) ? JSON.parse(fs.readFileSync(REQUEST_PATH, 'utf8')) : {};
    const plan = fs.existsSync(PLAN_PATH) ? JSON.parse(fs.readFileSync(PLAN_PATH, 'utf8')) : {};
    const hasCapsule = fs.existsSync(MEMORY_PATH) || Boolean(request.capsuleHint?.hasCapsule);
    const capsuleRenderCount = Number(request.capsuleHint?.renderCount || 0);
    const directorPlan = buildCarouselDirectorPlan({ request, plan, hasCapsule, capsuleRenderCount });

    if (mode === '--prompt') {
        process.stdout.write(buildCarouselAgentPrompt({ request, directorPlan, hasCapsule }));
        return;
    }

    fs.writeFileSync(path.join(WORKSPACE, 'carousel_director_plan.json'), JSON.stringify(directorPlan, null, 2) + '\n', 'utf8');
    if (process.argv.includes('--with-prompt')) {
        fs.writeFileSync(path.join(WORKSPACE, 'carousel_prompt.txt'), buildCarouselAgentPrompt({ request, directorPlan, hasCapsule }), 'utf8');
    }
}

const isMain = process.argv[1] && process.argv[1].endsWith('carousel-director.mjs');
if (isMain) main();
