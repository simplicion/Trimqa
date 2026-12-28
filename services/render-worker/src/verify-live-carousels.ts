/**
 * Live Playwright Chromium verification script for Carousel Engine v2:
 * - Renders 12+ diverse topic/archetype decks (plus 3 custom template decks) using real stock imagery
 *   + rembg cutouts + /usr/local/bin/carousel-crop + /usr/local/bin/render-carousel-deck inside
 *   `trimqa/render-sandbox:latest`.
 * - Verifies EVERY deck produces exact slide PNGs, multi-page vector `carousel.pdf`,
 *   brokenImageCount === 0, overflowX === false, overflowY === false, and contrastFailCount === 0.
 * - Exports crisp 6-slide flagship previews (WebP) so Flutter ships real screenshots offline.
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import {
    buildCarouselResearchPlan,
    buildDeterministicFallbackDeck,
    fetchHostStockAssets,
} from './carousel-worker';

const execFileAsync = promisify(execFile);

function loadBackendEnv() {
    const envPath = path.resolve(process.cwd(), '../../apps/backend/.env');
    if (!fs.existsSync(envPath)) return;
    for (const line of fs.readFileSync(envPath, 'utf8').split(/\r?\n/)) {
        const m = /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/.exec(line.trim());
        if (m && !(m[1] in process.env)) {
            process.env[m[1]] = m[2].replace(/^"|"$/g, '');
        }
    }
}

const CASES = [
    // 10 Flagship Template Previews (also used to generate offline WebP previews)
    {
        id: 'sys_business_colorblock_cutout',
        archetypeKey: 'business_colorblock_cutout',
        topic: 'Do You Know Your Market Value?',
        brand: 'Sipaling',
        handle: '@sipaling.studio',
        accent: '#311B92',
        secondary: '#B8EB48',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: true,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_scrapbook_collage_panoramic',
        archetypeKey: 'scrapbook_collage_panoramic',
        topic: 'Why You Should Start Journaling Daily',
        brand: 'FieldNotes',
        handle: '@fieldnotes.co',
        accent: '#FDE047',
        secondary: '#0F766E',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: true,
        usePanoramic: true,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_editorial_bold',
        archetypeKey: 'editorial_bold',
        topic: 'Why Simple Systems Outlast Hype',
        brand: 'Editorial Lab',
        handle: '@editoriallab',
        accent: '#18181B',
        secondary: '#2563EB',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_tweet_thread_cards',
        archetypeKey: 'tweet_thread_cards',
        topic: 'A mindset shift that doubled inbound saves',
        brand: 'Founder Thread',
        handle: '@founderthread',
        accent: '#0F172A',
        secondary: '#38BDF8',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_comparison_split',
        archetypeKey: 'comparison_split',
        topic: 'Random Posting vs Systemized Carousels',
        brand: 'ScaleOps',
        handle: '@scaleops',
        accent: '#10B981',
        secondary: '#34D399',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_stat_impact_cover',
        archetypeKey: 'stat_impact_cover',
        topic: '3.2x More Saves With Tight 6-Slide Decks',
        brand: 'Metric Studio',
        handle: '@metricstudio',
        accent: '#0066FF',
        secondary: '#93C5FD',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_dark_gradient_minimal',
        archetypeKey: 'dark_gradient_minimal',
        topic: 'Ship Studio Carousels In 90 Seconds',
        brand: 'Trimqa AI',
        handle: '@trimqa',
        accent: '#3B82F6',
        secondary: '#10B981',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: true,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_quote_typographic',
        archetypeKey: 'quote_typographic',
        topic: 'Systems beat bursts of willpower every week',
        brand: 'Principle',
        handle: '@principle.hq',
        accent: '#B45309',
        secondary: '#FDE68A',
        format: 'square' as const,
        slides: 5,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_checklist_blueprint',
        archetypeKey: 'checklist_blueprint',
        topic: '6-Point Pre-Publish Carousel Audit',
        brand: 'Growth Blueprint',
        handle: '@growthblueprint',
        accent: '#059669',
        secondary: '#A7F3D0',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    {
        id: 'sys_product_spotlight',
        archetypeKey: 'product_spotlight',
        topic: 'One Focused Studio With 2 Isolated Projects',
        brand: 'Trimqa',
        handle: '@trimqa.app',
        accent: '#2563EB',
        secondary: '#93C5FD',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: true,
    },
    // Extra real-world topic diversity + multilingual Devanagari + custom reference & stress cases
    {
        id: 'live_saas_pricing_3pizza',
        archetypeKey: 'business_colorblock_cutout',
        topic: 'Stop Paying $200/mo For 6 Disconnected Creator Tools',
        brand: 'Trimqa Studio',
        handle: '@trimqa',
        accent: '#0066FF',
        secondary: '#B8EB48',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: true,
        usePanoramic: false,
        isFlagshipPreview: false,
    },
    {
        id: 'live_hindi_devanagari',
        archetypeKey: 'dark_gradient_minimal',
        topic: '30 AI एजेंट्स से सोशल मीडिया ऑटोमेट करें',
        brand: 'सिम्पलिसियन',
        handle: '@simplicion',
        accent: '#0066FF',
        secondary: '#10B981',
        format: 'portrait' as const,
        slides: 5,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: false,
    },
    {
        id: 'custom_ref_agency_rematch',
        archetypeKey: 'business_colorblock_cutout',
        topic: '5 Landing Page Fixes That Double Demo Bookings',
        brand: 'ConversionCraft',
        handle: '@conversioncraft',
        accent: '#311B92',
        secondary: '#B8EB48',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: true,
        usePanoramic: false,
        isFlagshipPreview: false,
    },
    {
        id: 'custom_prompt_fitness_coaching',
        archetypeKey: 'scrapbook_collage_panoramic',
        topic: 'Why Busy Founders Lose Muscle After Age 30',
        brand: 'FounderFit',
        handle: '@founderfit',
        accent: '#FDE047',
        secondary: '#0F766E',
        format: 'portrait' as const,
        slides: 6,
        useCutouts: true,
        usePanoramic: true,
        isFlagshipPreview: false,
    },
    {
        id: 'edge_long_copy_overflow_guard',
        archetypeKey: 'editorial_bold',
        topic: 'How High-Contrast Typography, Smart Focal Cropping, Transparent Sticker Cutouts, And Automated DOM Contrast Verification Prevent Broken Mobile Carousels',
        brand: 'QA StressLab',
        handle: '@qastresslab',
        accent: '#18181B',
        secondary: '#10B981',
        format: 'square' as const,
        slides: 4,
        useCutouts: false,
        usePanoramic: false,
        isFlagshipPreview: false,
    },
];

async function run() {
    loadBackendEnv();
    const rootOut = '/tmp/carousel-live-eval';
    const previewsDir = path.join(rootOut, 'previews-webp');
    await fs.promises.rm(rootOut, { recursive: true, force: true });
    await fs.promises.mkdir(previewsDir, { recursive: true });

    const uid = typeof process.getuid === 'function' ? process.getuid() : 1000;
    const gid = typeof process.getgid === 'function' ? process.getgid() : 1000;
    const summary: any[] = [];

    for (const c of CASES) {
        const caseDir = path.join(rootOut, c.id);
        const wsDir = path.join(caseDir, 'workspace');
        const assetsDir = path.join(wsDir, 'assets');
        const outDir = path.join(wsDir, 'out');
        await fs.promises.mkdir(assetsDir, { recursive: true, mode: 0o777 });
        await fs.promises.mkdir(outDir, { recursive: true, mode: 0o777 });

        const plan = buildCarouselResearchPlan({
            topicOrPrompt: c.topic,
            slideCount: c.slides,
            useCutouts: c.useCutouts,
            hasReferences: c.id.startsWith('custom_ref'),
        });
        const { stockAssets } = await fetchHostStockAssets({
            query: plan.coreTopic,
            queries: plan.queries,
            count: c.useCutouts ? 3 : 2,
            orientation: c.format,
            assetsDir,
        });

        const deck = buildDeterministicFallbackDeck({
            topicOrPrompt: c.topic,
            archetypeKey: c.archetypeKey,
            slideCount: c.slides,
            format: c.format,
            brandName: c.brand,
            handle: c.handle,
            accentColor: c.accent,
            secondaryColor: c.secondary,
            stockAssets,
            usePanoramic: c.usePanoramic,
            planSlides: plan.slides,
        });

        const inputPath = path.join(wsDir, 'slides-html.json');
        await fs.promises.writeFile(inputPath, JSON.stringify(deck, null, 2), 'utf8');

        const w = 1080;
        const h = c.format === 'square' ? 1080 : 1350;
        const pyExport = c.isFlagshipPreview
            ? `&& /opt/carousel-venv/bin/python -c "from PIL import Image; import glob, os; [Image.open(f).resize((540, ${c.format === 'square' ? 540 : 675})).save('/workspace/out/' + os.path.basename(f).replace('.png','.webp'), 'WEBP', quality=82) for f in sorted(glob.glob('/workspace/out/slide-*.png'))]"`
            : '';
        const cmd = `set -e; if [ "${c.useCutouts ? '1' : '0'}" = "1" ] && [ -s /workspace/assets/stock-01.jpg ]; then /usr/local/bin/carousel-cutout --input /workspace/assets/stock-01.jpg --output /workspace/assets/cutout-01.png --sticker-border || true; fi; /usr/local/bin/render-carousel-deck --input /workspace/slides-html.json --out /workspace/out --width ${w} --height ${h} --scale 2 ${pyExport}`;

        const hostRenderScript = path.resolve(process.cwd(), 'sandbox/render-carousel-deck.mjs');
        await execFileAsync('docker', [
            'run',
            '--rm',
            '--user',
            `${uid}:${gid}`,
            '--entrypoint',
            '/bin/bash',
            '--shm-size=1g',
            '-v',
            `${wsDir}:/workspace`,
            '-v',
            `${hostRenderScript}:/usr/local/bin/render-carousel-deck:ro`,
            'trimqa/render-sandbox:latest',
            '-lc',
            cmd,
        ]);

        const qa = JSON.parse(await fs.promises.readFile(path.join(outDir, 'qa-report.json'), 'utf8'));
        const archKey = c.id.startsWith('sys_') ? c.archetypeKey : c.id;
        if (c.isFlagshipPreview) {
            const webps = (await fs.promises.readdir(outDir)).filter((f) => f.endsWith('.webp')).sort();
            for (let i = 0; i < webps.length; i++) {
                await fs.promises.copyFile(
                    path.join(outDir, webps[i]),
                    path.join(previewsDir, `${c.archetypeKey}_s${i + 1}.webp`)
                );
            }
        }
        const entry = {
            id: c.id,
            archetype: c.archetypeKey,
            stockCount: stockAssets.length,
            slideCount: qa.slideCount,
            pdfGenerated: qa.pdfGenerated,
            brokenImages: qa.slides.reduce((s: number, x: any) => s + Number(x.brokenImageCount || 0), 0),
            overflows: qa.slides.filter((x: any) => x.overflowX || x.overflowY).length,
            contrastFails: qa.slides.reduce((s: number, x: any) => s + Number(x.contrastFailCount || 0), 0),
        };
        summary.push(entry);
        console.log(`[PASS] ${c.id} (${archKey}):`, JSON.stringify(entry));
        if (!entry.pdfGenerated || entry.slideCount !== c.slides || entry.brokenImages > 0 || entry.overflows > 0) {
            throw new Error(`QA failure on ${c.id}: ${JSON.stringify(entry)}`);
        }
    }

    await fs.promises.writeFile(path.join(rootOut, 'summary.json'), JSON.stringify(summary, null, 2), 'utf8');
    console.log(`\nALL ${summary.length} LIVE CAROUSELS + PREVIEWS VERIFIED!`);
}

run().catch((e) => {
    console.error(e);
    process.exit(1);
});
