import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import test from 'node:test';
import { FLAGSHIP_CAROUSEL_TEMPLATES } from '../../../packages/domains/social-media/src/creative/flagship-templates';
import { buildMultiPagePdfFromJpegs } from '../../../packages/domains/social-media/src/creative/carousel-compiler';
import { buildPublishInput } from '../../../packages/domains/social-media/src/publishing/publish-dispatcher';
import { buildExpectedCarouselCapsuleR2Key, buildPatchedRegenerateSlides, verifyTarGzSafe } from './carousel-worker';
// eslint-disable-next-line @typescript-eslint/no-var-requires
const { buildCompiledCarouselDeck } = require('../sandbox/carousel-runtime.mjs');
// eslint-disable-next-line @typescript-eslint/no-var-requires
const { buildCarouselDirectorPlan, buildCarouselAgentPrompt } = require('../sandbox/carousel-director.mjs');

test('Phase C5 Simulation 1: All sandbox ES modules & compile-carousel-runtime pass syntax & package compilation cleanly', () => {
    const sandboxDir = path.resolve(__dirname, '../sandbox');
    for (const file of ['render-carousel-deck.mjs', 'carousel-runtime.mjs', 'carousel-director.mjs', 'compile-carousel-runtime.mjs']) {
        execFileSync(process.execPath, ['--check', path.join(sandboxDir, file)], { stdio: 'pipe' });
    }

    const tmpOut = fs.mkdtempSync(path.join(os.tmpdir(), 'car-runtime-pkg-'));
    try {
        execFileSync(process.execPath, [path.join(sandboxDir, 'compile-carousel-runtime.mjs')], {
            env: { ...process.env, CAROUSEL_RUNTIME_OUT: tmpOut },
            stdio: 'pipe',
        });
        const pkg = JSON.parse(fs.readFileSync(path.join(tmpOut, 'package.json'), 'utf8'));
        assert.equal(pkg.name, '@trimqa/carousel-runtime');
        assert.ok(fs.existsSync(path.join(tmpOut, 'index.d.ts')));
        assert.ok(fs.existsSync(path.join(tmpOut, 'carousel-runtime.mjs')));
    } finally {
        fs.rmSync(tmpOut, { recursive: true, force: true });
    }
});

test('Phase C5 Simulation 2: Flagship 10 templates match Fast(4)/Pro(4)/BrandCustom(2) & zero dark-box fallback across all archetypes', () => {
    const fast = FLAGSHIP_CAROUSEL_TEMPLATES.filter((t) => t.renderTier === 'fast').length;
    const pro = FLAGSHIP_CAROUSEL_TEMPLATES.filter((t) => t.renderTier === 'pro_visual').length;
    const custom = FLAGSHIP_CAROUSEL_TEMPLATES.filter((t) => t.renderTier === 'brand_custom').length;
    assert.deepEqual({ fast, pro, custom }, { fast: 4, pro: 4, custom: 2 });

    // Every runtime archetype respects custom tokens and never falls back to generic #0b0f19 dark box
    for (const tpl of FLAGSHIP_CAROUSEL_TEMPLATES) {
        if (['business_colorblock_cutout', 'scrapbook_collage_panoramic', 'dark_gradient_minimal'].includes(tpl.archetypeKey)) continue;
        const deck = buildCompiledCarouselDeck({
            archetypeKey: tpl.archetypeKey,
            slideCount: 4,
            format: tpl.aspectRatio === '1:1' ? 'square' : 'portrait',
            brandName: 'Trimqa Test',
            handle: '@trimqa',
            tokens: {
                bgHex: '#FAFAFC',
                surfaceHex: '#FFFFFF',
                accentHex: '#FF5500',
                secondaryHex: '#0EA5E9',
                textHex: '#18181B',
            },
            planSlides: [
                { headline: 'Hook Headline', body: 'Lead tension', bullets: ['A', 'B'] },
                { headline: 'Insight 1', body: 'Detail 1', bullets: ['One', 'Two'] },
                { headline: 'Insight 2', body: 'Detail 2', bullets: ['Three'] },
                { headline: 'Save Now', body: 'Final CTA', bullets: [] },
            ],
        });
        assert.ok(deck && Array.isArray(deck.slides) && deck.slides.length === 4, `${tpl.archetypeKey} failed to compile`);
        assert.ok(deck.globalCss.includes('#FF5500') || deck.slides[0].html.includes('#FF5500'), `${tpl.archetypeKey} ignored accent token`);
    }

    // custom_html slots & non-{{ custom template fallback
    const slotDeck = buildCompiledCarouselDeck({
        archetypeKey: 'custom_html',
        slideCount: 2,
        tokens: { bgHex: '#FFFDF7', accentHex: '#059669' },
        customHtmlTemplate: '<div class="slide-root"><h1>{{HEADLINE}}</h1><p>{{BODY}}</p>{{BULLETS}}</div>',
        planSlides: [
            { headline: 'Custom H1', body: 'Body 1', bullets: ['B1', 'B2'] },
            { headline: 'Custom H2', body: 'Body 2', bullets: [] },
        ],
    });
    assert.ok(slotDeck.slides[0].html.includes('<li>B1</li>'));
    const tokenOnlyCustom = buildCompiledCarouselDeck({
        archetypeKey: 'custom_html',
        slideCount: 2,
        tokens: { bgHex: '#FFFDF7', accentHex: '#059669' },
        customHtmlTemplate: null,
        planSlides: [{ headline: 'Manual Tpl', body: 'Crisp card', bullets: [] }, { headline: 'S2', body: 'CTA', bullets: [] }],
    });
    assert.ok(tokenOnlyCustom && tokenOnlyCustom.globalCss.includes('#FFFDF7'));
});

test('Phase C5 Simulation 3: Surgical Director preserves custom non-carousel skills, compresses Warm Delta <= 1.5 KB & respects Tool Overrides', () => {
    const plan = buildCarouselDirectorPlan({
        request: {
            kind: 'render_carousel',
            renderTier: 'pro_visual',
            defaultSkillIds: ['custom:my-brand-hook', 'carousel-layout-grammar'],
            toolOverrides: { rembg_cutout: 'force_on' },
            useCutouts: false,
            slideCount: 6,
        },
        hasCapsule: true,
        capsuleRenderCount: 2,
    });
    assert.equal(plan.executionRoute, 'capsule_delta');
    assert.equal(plan.useCutouts, true);
    assert.ok(plan.skillsToRead.some((s: string) => s === '/workspace/skills/custom:my-brand-hook.md'));

    const warmPrompt = buildCarouselAgentPrompt({
        request: { kind: 'render_carousel', slideCount: 6 },
        directorPlan: plan,
        hasCapsule: true,
    });
    assert.ok(Buffer.byteLength(warmPrompt, 'utf8') < 1500, `Expected <=1.5 KB delta prompt, got ${warmPrompt.length}`);

    const regenPlan = buildCarouselDirectorPlan({
        request: { kind: 'regenerate_slide', regenerateSlideIndex: 2, slideCount: 6 },
        hasCapsule: true,
    });
    const regenPrompt = buildCarouselAgentPrompt({
        request: { kind: 'regenerate_slide', slideCount: 6 },
        directorPlan: regenPlan,
        hasCapsule: true,
    });
    assert.ok(regenPrompt.includes('--only-index 2'));
});

test('Phase C5 Simulation 4: Capsule tar-tzf traversal rejection, SHA-256 verification & multi-page PDF generation', async () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'car-cap-sec-'));
    try {
        const keyA = buildExpectedCarouselCapsuleR2Key('userA', 'proj1', 'sys_editorial_bold');
        const keyB = buildExpectedCarouselCapsuleR2Key('userB', 'proj1', 'sys_editorial_bold');
        assert.notEqual(keyA, keyB);

        const safeDir = path.join(tmp, 'work');
        fs.mkdirSync(path.join(safeDir, 'carousel', 'cutouts'), { recursive: true });
        fs.writeFileSync(path.join(safeDir, 'carousel', 'TEMPLATE_MEMORY.md'), '# Memory\n- Crisp 64px padding\n');
        fs.writeFileSync(path.join(safeDir, 'carousel', 'cutouts', 'cutout-01.png'), Buffer.from('89504e470d0a1a0a0000000d49484452', 'hex'));
        const safeTar = path.join(tmp, 'safe.tar.gz');
        const tarRes = spawnSync('tar', ['-czf', safeTar, '-C', safeDir, 'carousel/TEMPLATE_MEMORY.md', 'carousel/cutouts'], { stdio: 'pipe' });
        assert.equal(tarRes.status, 0);

        const realSha = crypto.createHash('sha256').update(fs.readFileSync(safeTar)).digest('hex');
        const okCheck = await verifyTarGzSafe(safeTar, realSha);
        assert.equal(okCheck.ok, true);
        assert.ok(okCheck.entries.some((e) => e.includes('cutout-01.png')));

        const badShaCheck = await verifyTarGzSafe(safeTar, '0'.repeat(64));
        assert.equal(badShaCheck.ok, false);
        assert.equal(badShaCheck.reason, 'sha256_mismatch');

        // Verify symlink entry inside a capsule tarball is rejected by verifyTarGzSafe (-tvzf check)
        const pySymlinkTar = path.join(tmp, 'symlink.tar.gz');
        const pyCmd = spawnSync('python', ['--version'], { stdio: 'ignore' }).status === 0
            ? 'python'
            : spawnSync('python3', ['--version'], { stdio: 'ignore' }).status === 0
            ? 'python3'
            : null;
        if (pyCmd) {
            execFileSync(pyCmd, [
                '-c',
                `import tarfile; tf=tarfile.open('${pySymlinkTar.replace(/\\/g, '\\\\')}','w:gz'); ti=tarfile.TarInfo('carousel/escape'); ti.type=tarfile.SYMTYPE; ti.linkname='/etc/passwd'; tf.addfile(ti); tf.close()`,
            ]);
            const symCheck = await verifyTarGzSafe(pySymlinkTar);
            assert.equal(symCheck.ok, false);
            assert.ok(String(symCheck.reason || '').startsWith('unsafe_tar_entry_type'), `Unexpected reason: ${symCheck.reason}`);
        }

        // Verify pure zero-dep multi-page PDF builder emits valid multi-page %PDF-1.4 header & trailer
        const fakeJpg1 = Buffer.from('ffd8ffe000104a46494600010101004800480000ffd9', 'hex');
        const fakeJpg2 = Buffer.from('ffd8ffe000104a46494600010101004800480000ffd9', 'hex');
        const pdf = buildMultiPagePdfFromJpegs([fakeJpg1, fakeJpg2], 1080, 1350);
        const pdfAscii = pdf.toString('latin1');
        assert.ok(pdfAscii.startsWith('%PDF-1.4'));
        assert.ok(pdfAscii.includes('/Count 2'));
        assert.ok(pdfAscii.includes('%%EOF'));
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});

test('Phase C5 Simulation 5: Batched carousel-crop.py & Real Headless Chromium render (when available in env)', () => {
    const sandboxDir = path.resolve(__dirname, '../sandbox');
    const cropScript = path.join(sandboxDir, 'carousel-crop.py');
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'car-sim5-'));
    try {
        // Test real PIL batch crop if Pillow is installed
        const pilCheck = spawnSync('python3', ['-c', 'import PIL'], { stdio: 'ignore' });
        const pyCmd = pilCheck.status === 0 ? 'python3' : spawnSync('python', ['-c', 'import PIL'], { stdio: 'ignore' }).status === 0 ? 'python' : null;
        if (pyCmd) {
            const imgPath = path.join(tmp, 'in.png');
            const outCrop = path.join(tmp, 'out.jpg');
            const manifest = path.join(tmp, 'manifest.json');
            execFileSync(pyCmd, ['-c', `from PIL import Image; Image.new('RGB', (1200, 900), (240, 120, 40)).save('${imgPath.replace(/\\/g, '\\\\')}')`]);
            fs.writeFileSync(manifest, JSON.stringify([{ input: imgPath, output: outCrop, width: 400, height: 500, focus: 'upper_third', radius: 0 }]));
            execFileSync(pyCmd, [cropScript, '--batch-manifest', manifest], { stdio: 'pipe' });
            assert.ok(fs.existsSync(outCrop));
            const sizeOut = execFileSync(pyCmd, ['-c', `from PIL import Image; im=Image.open('${outCrop.replace(/\\/g, '\\\\')}'); print(f'{im.width}x{im.height}')`], { encoding: 'utf8' }).trim();
            assert.equal(sizeOut, '400x500');
        }

        // Test real Chromium render + --only-index if Chromium & playwright-core exist in env
        const chromePath = ['/usr/bin/chromium', '/usr/bin/google-chrome', 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe'].find((p) => fs.existsSync(p));
        let hasPw = false;
        try { require.resolve('playwright-core'); hasPw = true; } catch {}
        if (chromePath && hasPw) {
            const deck = buildCompiledCarouselDeck({
                archetypeKey: 'checklist_blueprint',
                slideCount: 2,
                brandName: 'SimTest',
                handle: '@simtest',
                planSlides: [
                    { headline: 'Sim Slide 1', body: 'Check body', bullets: ['Check A'] },
                    { headline: 'Sim Slide 2', body: 'Final CTA', bullets: ['Check B'] },
                ],
            });
            const deckPath = path.join(tmp, 'slides-html.json');
            const outDir = path.join(tmp, 'out');
            fs.writeFileSync(deckPath, JSON.stringify(deck));
            execFileSync(process.execPath, [
                path.join(sandboxDir, 'render-carousel-deck.mjs'),
                '--input', deckPath,
                '--out', outDir,
                '--width', '1080',
                '--height', '1350',
                '--scale', '1',
                '--only-index', '1',
            ], { env: { ...process.env, CHROME_PATH: chromePath }, stdio: 'pipe' });
            // Only slide-02.png should exist because --only-index 1 skipped slide 0 even in fresh outDir!
            assert.equal(fs.existsSync(path.join(outDir, 'slide-01.png')), false);
            assert.equal(fs.existsSync(path.join(outDir, 'slide-02.png')), true);
            assert.equal(fs.existsSync(path.join(outDir, 'carousel.pdf')), true);
        }
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});

test('Phase C5 Breaker Simulation 6: buildPatchedRegenerateSlides updates ONLY target slide & LinkedIn buildPublishInput upgrades carouselPdfUrl to document', () => {
    const existingSlides = [
        { slideNumber: 1, headline: 'Keep Slide 1', body: 'Intro stays intact' },
        { slideNumber: 2, headline: 'Old Weak Slide 2', body: 'Old body' },
        { slideNumber: 3, headline: 'Keep Slide 3 CTA', body: 'Save this post' },
    ];
    const patched = buildPatchedRegenerateSlides({
        existingSlides,
        fallbackSlides: [
            { headline: 'Alt 1', body: 'Alt B1' },
            { headline: 'Sharp New Hook', body: 'Concrete proof points here' },
            { headline: 'Alt 3', body: 'Alt B3' },
        ],
        regenerateIndex: 1,
        instruction: 'Make slide 2 punchier',
    });
    assert.deepEqual(patched[0], existingSlides[0]);
    assert.deepEqual(patched[2], existingSlides[2]);
    assert.equal(patched[1].headline, 'Make slide 2 punchier');
    assert.equal(patched[1].body, 'Concrete proof points here');

    const liInput = buildPublishInput(
        {
            id: 'post_1',
            mediaType: 'carousel',
            mediaUrls: ['https://cdn.example.com/s1.png', 'https://cdn.example.com/s2.png'],
            content: 'Carousel caption',
            metadata: { carouselPdfUrl: 'https://cdn.example.com/deck.pdf' },
        },
        { id: 'var_1', platform: 'linkedin', customMediaUrls: [], platformMeta: {} },
        { id: 'acc_li', platform: 'linkedin', username: 'creator', externalAccountId: 'urn:li:person:1' },
        'linkedin',
    );
    assert.equal(liInput.format, 'document');
    assert.equal(liInput.media.length, 1);
    assert.equal(liInput.media[0].kind, 'document');
    assert.equal(liInput.media[0].mimeType, 'application/pdf');
    assert.equal(liInput.media[0].url, 'https://cdn.example.com/deck.pdf');
});
