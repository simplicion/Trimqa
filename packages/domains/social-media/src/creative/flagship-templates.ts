export type CarouselCategory =
    | 'All'
    | 'Educational'
    | 'Storyteller'
    | 'Comparison'
    | 'Data'
    | 'Quote'
    | 'Scrapbook'
    | 'Product'
    | 'Custom';

export const CAROUSEL_CATEGORIES: CarouselCategory[] = [
    'All',
    'Educational',
    'Storyteller',
    'Comparison',
    'Data',
    'Quote',
    'Scrapbook',
    'Product',
    'Custom',
];

export interface CarouselSampleSlide {
    index: number;
    layout: 'hook' | 'bullets' | 'split' | 'comparison' | 'stat' | 'quote' | 'cta' | 'scrapbook';
    eyebrow: string;
    headline: string;
    highlightWords?: string[];
    body?: string;
    bullets?: string[];
    ctaLabel?: string;
    footerHandle: string;
}

export type CarouselRenderTier = 'fast' | 'pro_visual' | 'brand_custom';

export interface FlagshipCarouselTemplate {
    id: string;
    archetypeKey: string;
    name: string;
    category: Exclude<CarouselCategory, 'All' | 'Custom'>;
    renderTier: CarouselRenderTier;
    description: string;
    aspectRatio: '4:5' | '1:1';
    slideCountDefault: number;
    isSystem: true;
    supportsCutouts: boolean;
    supportsPanoramic: boolean;
    useStockPhotos: boolean;
    generatePdf: boolean;
    defaultSkillIds: string[];
    designTokens: {
        bgHex: string;
        surfaceHex: string;
        accentHex: string;
        secondaryHex: string;
        textHex: string;
        headlineFont: string;
        bodyFont: string;
        styleTag: string;
    };
    sampleSlides: CarouselSampleSlide[];
}

export function buildOfficialCarouselPreviewR2Keys(archetypeKey: string, count = 6): string[] {
    const clean = String(archetypeKey || '').trim().replace(/[^a-zA-Z0-9_-]/g, '');
    const safeCount = Math.max(1, Math.min(12, count));
    return Array.from({ length: safeCount }, (_, i) => {
        const nn = String(i + 1).padStart(2, '0');
        return `official-carousel-templates/${clean}/slide-${nn}.png`;
    });
}

export function buildOfficialCarouselPreviewUrls(archetypeKey: string, count = 6): string[] {
    const clean = encodeURIComponent(String(archetypeKey || '').trim());
    const safeCount = Math.max(1, Math.min(12, count));
    return Array.from({ length: safeCount }, (_, i) => `/api/v1/social-media/creative/official/${clean}/slides/${i + 1}.png`);
}

export const FLAGSHIP_CAROUSEL_TEMPLATES: FlagshipCarouselTemplate[] = [
    {
        id: 'sys_business_colorblock_cutout',
        archetypeKey: 'business_colorblock_cutout',
        name: 'Market Value Cutout',
        category: 'Educational',
        renderTier: 'brand_custom',
        description: 'Crisp white cards with royal cobalt & lime blocks, transparent cutout portrait, and swipe footer.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: true,
        supportsPanoramic: false,
        useStockPhotos: true,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-layout-grammar', 'carousel-stock-cutouts', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#FFFFFF',
            surfaceHex: '#F3F6FA',
            accentHex: '#311B92',
            secondaryHex: '#B8EB48',
            textHex: '#111827',
            headlineFont: 'Plus Jakarta Sans',
            bodyFont: 'Inter',
            styleTag: 'Color-Block Cutout',
        },
        sampleSlides: [
            {
                index: 0,
                layout: 'hook',
                eyebrow: '@yourbrand',
                headline: 'Do You Know Your Market Value?',
                highlightWords: ['Market Value?'],
                body: 'Understanding your true positioning is the first step to scaling with confidence.',
                ctaLabel: 'Swipe ->',
                footerHandle: 'www.yourbrand.com',
            },
            {
                index: 1,
                layout: 'bullets',
                eyebrow: '02 / OVERVIEW',
                headline: 'Why Market Value Matters',
                highlightWords: ['Matters'],
                body: 'Your value equals your strongest commercial moat.',
                bullets: [
                    'Sets you apart from generic alternatives',
                    'Helps you price offers with confidence',
                    'Attracts loyal repeat buyers',
                ],
                ctaLabel: 'Next',
                footerHandle: '@yourbrand',
            },
            {
                index: 2,
                layout: 'split',
                eyebrow: '03 / WARNING',
                headline: 'What Happens When You Ignore It?',
                highlightWords: ['Ignore It?'],
                body: 'Weak positioning forces you into endless price wars.',
                bullets: ['Confusing brand message', 'Inconsistent inbound leads', 'Higher customer churn'],
                footerHandle: '@yourbrand',
            },
            {
                index: 3,
                layout: 'bullets',
                eyebrow: '04 / FRAMEWORK',
                headline: 'How to Identify Your Value',
                highlightWords: ['Your Value'],
                body: 'Four checks before you write your next offer:',
                bullets: [
                    '1. Study your highest-retention buyers',
                    '2. Isolate one unmistakable differentiator',
                    '3. Collect verbatim customer phrasing',
                    '4. Align every slide around that promise',
                ],
                footerHandle: '@yourbrand',
            },
            {
                index: 4,
                layout: 'split',
                eyebrow: '05 / EXECUTION',
                headline: 'How We Help You Unlock It',
                highlightWords: ['Unlock It'],
                body: 'Research plus crisp visual storytelling turn browsers into inbound leads.',
                bullets: ['Clear brand positioning pillars', 'Thumb-stopping visual proof'],
                footerHandle: '@yourbrand',
            },
            {
                index: 5,
                layout: 'cta',
                eyebrow: '06 / NEXT STEP',
                headline: 'Ready to Elevate Your Market Value?',
                highlightWords: ['Market Value?'],
                body: 'Save this breakdown for your next launch and follow for weekly frameworks.',
                ctaLabel: 'Save & Follow',
                footerHandle: '@yourbrand',
            },
        ],
    },
    {
        id: 'sys_scrapbook_collage_panoramic',
        archetypeKey: 'scrapbook_collage_panoramic',
        name: 'Journal Scrapbook',
        category: 'Scrapbook',
        renderTier: 'brand_custom',
        description: 'Tactile tilted grid-paper sheets, binder clip accents, handwritten display headings, and seamless pan cutouts.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: true,
        supportsPanoramic: true,
        useStockPhotos: true,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-layout-grammar', 'carousel-stock-cutouts', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#1D2B36',
            surfaceHex: '#FAF9F5',
            accentHex: '#FDE047',
            secondaryHex: '#0F766E',
            textHex: '#0F172A',
            headlineFont: 'Caveat',
            bodyFont: 'Inter',
            styleTag: 'Panoramic Collage',
        },
        sampleSlides: [
            {
                index: 0,
                layout: 'scrapbook',
                eyebrow: 'FIELD NOTES',
                headline: 'Why You Should Start Journaling',
                highlightWords: ['Journaling'],
                body: 'Clear Mind. Better Decisions.',
                ctaLabel: 'Turn Page ->',
                footerHandle: '@yourbrand',
            },
            {
                index: 1,
                layout: 'scrapbook',
                eyebrow: 'NOTE 01',
                headline: 'It Keeps You Focused on Goals',
                body: 'Write down every morning:',
                bullets: ['Daily priority target', 'Monthly milestone metric', 'One friction to remove today'],
                footerHandle: '@yourbrand',
            },
            {
                index: 2,
                layout: 'scrapbook',
                eyebrow: 'NOTE 02',
                headline: 'Spot Patterns Before Burnout Hits',
                body: 'Ten quiet minutes reveals which habits energize you vs drain your week.',
                footerHandle: '@yourbrand',
            },
            {
                index: 3,
                layout: 'scrapbook',
                eyebrow: 'NOTE 03',
                headline: 'Capture Raw Content Ideas Daily',
                body: 'Your sharpest hooks come from real frustrations written down in the moment.',
                footerHandle: '@yourbrand',
            },
            {
                index: 4,
                layout: 'scrapbook',
                eyebrow: 'NOTE 04',
                headline: '5-Minute Evening Reset Prompt',
                bullets: ['What moved the needle?', 'What needs a smaller scope?', 'First task tomorrow morning'],
                footerHandle: '@yourbrand',
            },
            {
                index: 5,
                layout: 'cta',
                eyebrow: 'BOOKMARK',
                headline: 'Save This Template For Tonight',
                body: 'Try three nights in a row and notice how much lighter your mornings feel.',
                ctaLabel: 'Save For Later',
                footerHandle: '@yourbrand',
            },
        ],
    },
    {
        id: 'sys_editorial_bold',
        archetypeKey: 'editorial_bold',
        name: 'Clean Editorial',
        category: 'Educational',
        renderTier: 'fast',
        description: 'High-contrast magazine typography with serif focal words and balanced whitespace for thought leadership.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: false,
        supportsPanoramic: false,
        useStockPhotos: false,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#FAF8F5',
            surfaceHex: '#FFFFFF',
            accentHex: '#18181B',
            secondaryHex: '#2563EB',
            textHex: '#111827',
            headlineFont: 'Playfair Display',
            bodyFont: 'Inter',
            styleTag: 'Editorial Serif',
        },
        sampleSlides: [
            { index: 0, layout: 'hook', eyebrow: 'EDITORIAL', headline: 'Why Simple Systems Outlast Hype', body: 'Five principles behind durable creator brands.', ctaLabel: 'Read Issue ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'bullets', eyebrow: '01 / SIGNAL', headline: 'Clarity Beats Volume', body: 'Publish one sharp insight instead of seven vague reminders.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'split', eyebrow: '02 / DEPTH', headline: 'Teach From Real Proof', body: 'Show screenshots, real workflows, and specific trade-offs.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'bullets', eyebrow: '03 / CADENCE', headline: 'Build Repeatable Templates', body: 'Recognizable visual grammar builds memory faster than novelty.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'stat', eyebrow: '04 / RETENTION', headline: 'Optimize For Saves First', body: 'Bookmarks signal practical reference value to every algorithm.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: 'FINALE', headline: 'Bookmark This For Your Next Deck', body: 'Follow along for weekly breakdowns.', ctaLabel: 'Save Post', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_tweet_thread_cards',
        archetypeKey: 'tweet_thread_cards',
        name: 'Thread Story Cards',
        category: 'Storyteller',
        renderTier: 'fast',
        description: 'Familiar minimalist social card frames with avatar header, conversational pacing, and crisp spacing.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: false,
        supportsPanoramic: false,
        useStockPhotos: false,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#F1F5F9',
            surfaceHex: '#FFFFFF',
            accentHex: '#0F172A',
            secondaryHex: '#0284C7',
            textHex: '#0F172A',
            headlineFont: 'Inter',
            bodyFont: 'Inter',
            styleTag: 'Social Thread Card',
        },
        sampleSlides: [
            { index: 0, layout: 'hook', eyebrow: 'THREAD', headline: 'A subtle mindset shift that changed how we ship content:', body: 'Stop designing slides like flyers. Design them like fast conversations.', ctaLabel: '1 / 6 ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'bullets', eyebrow: '2 / 6', headline: 'Lead with tension, not greetings', body: 'Skip the warm-up sentence. Open right inside the bottleneck your reader already feels.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'bullets', eyebrow: '3 / 6', headline: 'One idea per frame', body: 'When two concepts fight on one card, readers swipe past without absorbing either.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'bullets', eyebrow: '4 / 6', headline: 'Short lines read effortlessly on mobile', body: 'Keep paragraphs under 3 lines with clear spacing around every thought.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'bullets', eyebrow: '5 / 6', headline: 'Close with one clean action', body: 'Ask for a bookmark, a reply keyword, or a single next step.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: '6 / 6', headline: 'Want the repeatable checklist?', body: 'Save this thread and keep publishing with zero friction.', ctaLabel: 'Save Thread', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_comparison_split',
        archetypeKey: 'comparison_split',
        name: 'Before vs After Split',
        category: 'Comparison',
        renderTier: 'pro_visual',
        description: 'High-contrast two-column comparison architecture pairing old friction against the modern workflow.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: false,
        supportsPanoramic: false,
        useStockPhotos: true,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-layout-grammar', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#0F172A',
            surfaceHex: '#1E293B',
            accentHex: '#10B981',
            secondaryHex: '#EF4444',
            textHex: '#F8FAFC',
            headlineFont: 'Space Grotesk',
            bodyFont: 'Inter',
            styleTag: 'Split Comparison',
        },
        sampleSlides: [
            { index: 0, layout: 'comparison', eyebrow: 'VS', headline: 'Random Posting vs Systemized Carousels', body: 'See what separates forgotten posts from bookmarked assets.', ctaLabel: 'Compare ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'comparison', eyebrow: 'SLIDE 1', headline: 'Vague Headline vs Specific Hook', bullets: ['Before: "Tips for growth"', 'After: "5 Hook Fixes For More Saves"'], body: 'Specificity wins the thumb stop.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'comparison', eyebrow: 'DENSITY', headline: 'Wall of Text vs Scannable Cards', bullets: ['Before: 120 dense words', 'After: 25 crisp words + contrast'], body: 'Whitespace boosts read-through completion.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'comparison', eyebrow: 'ASSETS', headline: 'Generic Clipart vs Real Stock Cutouts', bullets: ['Before: Flat templates', 'After: Grounded photos & clean cutouts'], body: 'Visual credibility raises trust immediately.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'comparison', eyebrow: 'CLOSE', headline: 'No Ask vs Clear Save CTA', bullets: ['Before: Fade out silently', 'After: Single focused action pill'], body: 'Tell readers what to do next.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: 'ACTION', headline: 'Switch Your Next Deck To System Mode', body: 'Save this side-by-side rubric before designing Slide 1.', ctaLabel: 'Save Rubric', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_stat_impact_cover',
        archetypeKey: 'stat_impact_cover',
        name: 'Metric & Data Proof',
        category: 'Data',
        renderTier: 'pro_visual',
        description: 'Bold numeric callout slides with clean SVG bars and evidence-first insight hierarchy for LinkedIn & B2B.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: false,
        supportsPanoramic: false,
        useStockPhotos: false,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#FFFFFF',
            surfaceHex: '#F8FAFC',
            accentHex: '#0066FF',
            secondaryHex: '#0F172A',
            textHex: '#0F172A',
            headlineFont: 'Space Grotesk',
            bodyFont: 'Inter',
            styleTag: 'Data & Proof',
        },
        sampleSlides: [
            { index: 0, layout: 'stat', eyebrow: 'DATA BRIEF', headline: '3.2x More Saves When Value Fits In 6 Slides', body: 'Why tight pacing beats padded 12-slide decks.', ctaLabel: 'See Breakdown ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'stat', eyebrow: 'FINDING 01', headline: '0.8s Decision Window on Mobile Feeds', body: 'Your cover typography size decides whether thumbs pause or scroll.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'stat', eyebrow: 'FINDING 02', headline: '64px Safe Padding Prevents Crop Clipping', body: 'Keep key numbers clear of top headers and bottom carousel dots.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'stat', eyebrow: 'FINDING 03', headline: 'One Metric Per Chart Wins Attention', body: 'Replace busy multi-line legends with one highlighted bar.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'stat', eyebrow: 'FINDING 04', headline: 'Native LinkedIn PDF Boosts Swipe Dwell Time', body: 'Export crisp vector PDFs so slide text stays sharp at every zoom.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: 'TAKEAWAY', headline: 'Apply These Guardrails To Your Next Report', body: 'Save this reference and share with your content team.', ctaLabel: 'Bookmark Data', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_dark_gradient_minimal',
        archetypeKey: 'dark_gradient_minimal',
        name: 'Obsidian Neon Studio',
        category: 'Educational',
        renderTier: 'pro_visual',
        description: 'Deep slate studio dark mode with crisp cobalt badges and luminous bordered cards built for AI & tech.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: true,
        supportsPanoramic: false,
        useStockPhotos: true,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-layout-grammar', 'carousel-stock-cutouts', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#09090B',
            surfaceHex: '#18181B',
            accentHex: '#3B82F6',
            secondaryHex: '#10B981',
            textHex: '#FAFAFA',
            headlineFont: 'Space Grotesk',
            bodyFont: 'Inter',
            styleTag: 'Tech Studio Dark',
        },
        sampleSlides: [
            { index: 0, layout: 'hook', eyebrow: 'AI WORKFLOW', headline: 'Build Studio Carousels In 90 Seconds', highlightWords: ['90 Seconds'], body: 'Without bloated design suites or generic templates.', ctaLabel: 'Explore Stack ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'bullets', eyebrow: 'LAYER 01', headline: 'Hook-First Structure', body: 'Every slide owns one job from open loop to CTA.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'bullets', eyebrow: 'LAYER 02', headline: 'Grounded Stock Photography', body: 'Pull curated commercial-safe photos and crisp cutouts automatically.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'bullets', eyebrow: 'LAYER 03', headline: 'Browser-Level DOM QA', body: 'Catch overflows and low contrast before a single slide ships.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'bullets', eyebrow: 'LAYER 04', headline: 'Vector PDF + 2x PNG Output', body: 'Publish cleanly to both Instagram 4:5 and LinkedIn Document posts.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: 'SHIP IT', headline: 'Turn One Idea Into 6 Crisp Slides Today', body: 'Save this workflow blueprint for your next drop.', ctaLabel: 'Save Workflow', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_quote_typographic',
        archetypeKey: 'quote_typographic',
        name: 'Minimal Quote Card',
        category: 'Quote',
        renderTier: 'fast',
        description: 'Evergreen quotation frames with oversized serif quotation marks, calm linen paper tone, and author attribution pill.',
        aspectRatio: '1:1',
        slideCountDefault: 5,
        isSystem: true,
        supportsCutouts: false,
        supportsPanoramic: false,
        useStockPhotos: false,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#F5EFE6',
            surfaceHex: '#FFFDF9',
            accentHex: '#B45309',
            secondaryHex: '#1F2937',
            textHex: '#1F2937',
            headlineFont: 'Playfair Display',
            bodyFont: 'Inter',
            styleTag: 'Minimal Quote',
        },
        sampleSlides: [
            { index: 0, layout: 'quote', eyebrow: 'PRINCIPLE', headline: '"Consistency is built on frictionless systems, not bursts of willpower."', body: 'Swipe for 4 corollaries worth keeping.', ctaLabel: 'Swipe ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'quote', eyebrow: '02', headline: '"Make the right creative decision the easiest click of your morning."', body: 'Defaults outperform motivation every time.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'quote', eyebrow: '03', headline: '"Clear positioning makes even simple visuals unforgettable."', body: 'Start with what you actually solve.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'quote', eyebrow: '04', headline: '"Publish, measure saves, tighten the hook, repeat weekly."', body: 'Let audience retention train your taste.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'cta', eyebrow: 'SAVE', headline: 'Which line hit closest today?', body: 'Save this set and revisit it before your next sprint.', ctaLabel: 'Save Quotes', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_checklist_blueprint',
        archetypeKey: 'checklist_blueprint',
        name: 'Step-by-Step Checklist',
        category: 'Educational',
        renderTier: 'fast',
        description: 'Numbered badge headers, check-row cards, and tactical progression readers bookmark immediately.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: false,
        supportsPanoramic: false,
        useStockPhotos: false,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#F8FAFC',
            surfaceHex: '#FFFFFF',
            accentHex: '#059669',
            secondaryHex: '#0F172A',
            textHex: '#0F172A',
            headlineFont: 'Plus Jakarta Sans',
            bodyFont: 'Inter',
            styleTag: 'Tactical Checklist',
        },
        sampleSlides: [
            { index: 0, layout: 'hook', eyebrow: 'CHECKLIST', headline: 'Pre-Publish Carousel Audit in 60 Seconds', body: '6 checks before hitting schedule.', ctaLabel: 'Start Audit ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'bullets', eyebrow: 'STEP 01', headline: 'Cover Passes The 1-Second Skim', bullets: ['Under 10 words on Slide 1', '1 highlighted phrase stands out', 'Clear swipe indicator visible'], body: 'Never bury the point.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'bullets', eyebrow: 'STEP 02', headline: 'Zero Crowded Margins', bullets: ['Generous breathing whitespace', 'Body font readable without zooming'], body: 'Protect legibility on small screens.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'bullets', eyebrow: 'STEP 03', headline: 'Concrete Example on Slide 3', bullets: ['Show a real workflow or screenshot', 'Avoid generic abstract adjectives'], body: 'Specificity drives shares.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'bullets', eyebrow: 'STEP 04', headline: 'Aligned First Comment & Caption', bullets: ['First 2 lines complement Slide 1', 'Relevant hashtags appended cleanly'], body: 'Turn impressions into engagement.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: 'DONE', headline: 'Run This Checklist Before Every Drop', body: 'Save so you never publish a rushed deck again.', ctaLabel: 'Save Checklist', footerHandle: '@yourbrand' },
        ],
    },
    {
        id: 'sys_product_spotlight',
        archetypeKey: 'product_spotlight',
        name: 'Product & SaaS UI',
        category: 'Product',
        renderTier: 'pro_visual',
        description: 'Clean showcase card layout with feature pill tags, focused callout blocks, and app-store/link CTA footer.',
        aspectRatio: '4:5',
        slideCountDefault: 6,
        isSystem: true,
        supportsCutouts: true,
        supportsPanoramic: false,
        useStockPhotos: true,
        generatePdf: true,
        defaultSkillIds: ['carousel-hook-psychology', 'carousel-layout-grammar', 'carousel-stock-cutouts', 'carousel-cta-conversion'],
        designTokens: {
            bgHex: '#EFF6FF',
            surfaceHex: '#FFFFFF',
            accentHex: '#2563EB',
            secondaryHex: '#0F172A',
            textHex: '#0F172A',
            headlineFont: 'Plus Jakarta Sans',
            bodyFont: 'Inter',
            styleTag: 'Product Showcase',
        },
        sampleSlides: [
            { index: 0, layout: 'hook', eyebrow: 'PRODUCT TOUR', headline: 'One Focused Tool For Creator Teams', body: 'Inside the exact workflow keeping launches on schedule.', ctaLabel: 'Tour Inside ->', footerHandle: '@yourbrand' },
            { index: 1, layout: 'split', eyebrow: 'FEATURE 01', headline: 'Zero Tab-Switching Between Draft & Design', body: 'Move straight from calendar brief to polished slides.', footerHandle: '@yourbrand' },
            { index: 2, layout: 'split', eyebrow: 'FEATURE 02', headline: 'Isolated Brand Context Per Workspace', body: 'Palette, handle, and audience stay locked to each project.', footerHandle: '@yourbrand' },
            { index: 3, layout: 'split', eyebrow: 'FEATURE 03', headline: 'Instant Single-Slide Redo', body: 'Tweak one frame without regenerating the whole deck.', footerHandle: '@yourbrand' },
            { index: 4, layout: 'split', eyebrow: 'FEATURE 04', headline: 'Self-Learning Format Memory', body: 'Double down automatically on layouts earning real saves.', footerHandle: '@yourbrand' },
            { index: 5, layout: 'cta', eyebrow: 'TRY IT', headline: 'Launch Your Next Campaign Faster', body: 'Save this tour or comment below for the walkthrough link.', ctaLabel: 'Try Free', footerHandle: '@yourbrand' },
        ],
    },
];

export function listFlagshipTemplates(category?: string): FlagshipCarouselTemplate[] {
    const cleanCat = String(category || 'All').trim().toLowerCase();
    if (!cleanCat || cleanCat === 'all') return FLAGSHIP_CAROUSEL_TEMPLATES;
    return FLAGSHIP_CAROUSEL_TEMPLATES.filter((t) => t.category.toLowerCase() === cleanCat);
}

export function findFlagshipTemplate(idOrKey: string): FlagshipCarouselTemplate | null {
    const clean = String(idOrKey || '').trim();
    if (!clean) return null;
    return (
        FLAGSHIP_CAROUSEL_TEMPLATES.find((t) => t.id === clean || t.archetypeKey === clean) || null
    );
}
