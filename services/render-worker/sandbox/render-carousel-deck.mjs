#!/usr/bin/env node
/**
 * Render HTML/CSS carousel slides via Playwright Chromium into:
 *   - slide-01.png .. slide-NN.png @ 2x DPR crisp PNGs
 *   - carousel.pdf (multi-page unflattened vector-text LinkedIn PDF)
 *   - qa-report.json (overflow, contrast, edge-clip telemetry + single-pass CSS repair flag)
 */
import fs from 'fs';
import path from 'path';
import { createRequire } from 'module';

const require = createRequire(import.meta.url);
let chromium;
try {
    ({ chromium } = require('playwright-core'));
} catch {
    ({ chromium } = require('/opt/carousel-tools/node_modules/playwright-core'));
}

function parseArgs(argv) {
    const out = {};
    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i];
        if (!arg.startsWith('--')) continue;
        const key = arg.slice(2);
        const next = argv[i + 1];
        if (!next || next.startsWith('--')) out[key] = 'true';
        else {
            out[key] = next;
            i++;
        }
    }
    return out;
}

function parseRgb(str) {
    const m = /rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)/i.exec(String(str || ''));
    if (!m) return null;
    return { r: Number(m[1]), g: Number(m[2]), b: Number(m[3]), a: m[4] !== undefined ? Number(m[4]) : 1 };
}

function relLuminance(c) {
    const norm = [c.r, c.g, c.b].map((v) => {
        const s = v / 255;
        return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * norm[0] + 0.7152 * norm[1] + 0.0722 * norm[2];
}

function contrastRatio(fg, bg) {
    const l1 = relLuminance(fg);
    const l2 = relLuminance(bg);
    return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

async function auditSlideDom(page, width, height) {
    const metrics = await page.evaluate(({ W, H }) => {
        const root = document.querySelector('.slide-root') || document.body;
        const overflowY = root.scrollHeight > H + 4;
        const overflowX = root.scrollWidth > W + 4;
        const imgs = Array.from(document.querySelectorAll('img'));
        const brokenImages = [];
        const cutoutRects = [];
        for (const img of imgs) {
            if (!img.complete || img.naturalWidth === 0) {
                brokenImages.push(img.getAttribute('src') || img.alt || 'img');
            } else if (img.dataset?.cutout === 'true' || img.classList.contains('cutout')) {
                const r = img.getBoundingClientRect();
                if (r.width > 0 && r.height > 0) cutoutRects.push({ left: r.left, right: r.right, top: r.top, bottom: r.bottom });
            }
        }
        const textNodes = Array.from(document.querySelectorAll('h1,h2,h3,p,li,span,a,div'));
        const samples = [];
        let edgeClipped = false;
        let cutoutOverlapCount = 0;
        for (const el of textNodes) {
            if (!el.textContent || !el.textContent.trim()) continue;
            if (el.children.length > 0 && !['H1', 'H2', 'H3', 'P', 'SPAN', 'LI'].includes(el.tagName)) continue;
            const rect = el.getBoundingClientRect();
            if (rect.width <= 0 || rect.height <= 0) continue;
            if (rect.left < 16 || rect.right > W - 16 || rect.top < 16 || rect.bottom > H - 16) {
                edgeClipped = true;
            }
            if (['H1', 'H2', 'H3', 'P', 'LI'].includes(el.tagName)) {
                for (const cr of cutoutRects) {
                    const ix = Math.max(0, Math.min(rect.right, cr.right) - Math.max(rect.left, cr.left));
                    const iy = Math.max(0, Math.min(rect.bottom, cr.bottom) - Math.max(rect.top, cr.top));
                    if (ix * iy > 4500) cutoutOverlapCount++;
                }
            }
            const style = getComputedStyle(el);
            let bgStr = style.backgroundColor;
            let cur = el.parentElement;
            while (cur && (!bgStr || bgStr === 'rgba(0, 0, 0, 0)' || bgStr === 'transparent')) {
                bgStr = getComputedStyle(cur).backgroundColor;
                cur = cur.parentElement;
            }
            if (!bgStr || bgStr === 'rgba(0, 0, 0, 0)' || bgStr === 'transparent') {
                bgStr = getComputedStyle(root).backgroundColor || 'rgb(255, 255, 255)';
            }
            samples.push({
                tag: el.tagName,
                fontSize: parseFloat(style.fontSize) || 24,
                color: style.color,
                bgColor: bgStr,
            });
        }
        return {
            overflowX,
            overflowY,
            edgeClipped,
            brokenImages,
            cutoutOverlapCount,
            scrollHeight: root.scrollHeight,
            scrollWidth: root.scrollWidth,
            samples,
        };
    }, { W: width, H: height });

    let minContrast = 21;
    let contrastFailCount = 0;
    for (const s of metrics.samples) {
        const fg = parseRgb(s.color);
        const bg = parseRgb(s.bgColor);
        if (!fg || !bg || bg.a < 0.25) continue;
        const ratio = contrastRatio(fg, bg);
        if (ratio < minContrast) minContrast = ratio;
        const required = s.fontSize >= 36 ? 3.0 : 4.5;
        if (ratio < required) contrastFailCount++;
    }

    return {
        overflowX: metrics.overflowX,
        overflowY: metrics.overflowY,
        edgeClipped: metrics.edgeClipped,
        brokenImageCount: metrics.brokenImages.length,
        brokenImages: metrics.brokenImages,
        cutoutOverlapCount: metrics.cutoutOverlapCount,
        scrollHeight: metrics.scrollHeight,
        scrollWidth: metrics.scrollWidth,
        minContrast: Number(minContrast.toFixed(2)),
        contrastFailCount,
    };
}

async function applyAutoOverflowRepair(page) {
    await page.addStyleTag({
        content: `
          .slide-root { padding: 48px !important; }
          .slide-root h1 { font-size: 90% !important; }
          .slide-root h2 { font-size: 90% !important; }
          .slide-root p, .slide-root li { font-size: 90% !important; line-height: 1.32 !important; }
        `,
    });
}

async function main() {
    const args = parseArgs(process.argv.slice(2));
    const inputPath = path.resolve(args.input || '/workspace/carousel/slides-html.json');
    const outDir = path.resolve(args.out || '/workspace/out');
    const width = Math.max(400, Number(args.width || 1080));
    const height = Math.max(400, Number(args.height || 1350));
    const scale = Math.max(1, Math.min(2, Number(args.scale || 2)));

    if (!fs.existsSync(inputPath)) {
        throw new Error(`Input file not found: ${inputPath}`);
    }
    fs.mkdirSync(outDir, { recursive: true });

    const payload = JSON.parse(fs.readFileSync(inputPath, 'utf8'));
    const slidesHtml = Array.isArray(payload.slides) ? payload.slides : [];
    const globalCss = typeof payload.globalCss === 'string' ? payload.globalCss : '';
    const panoramicPairs = Array.isArray(payload.panoramicSpreads) ? payload.panoramicSpreads : [];
    if (slidesHtml.length === 0) {
        throw new Error('slides array is empty in slides-html.json');
    }

    const browser = await chromium.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/chromium',
        headless: true,
        args: [
            '--no-sandbox',
            '--disable-setuid-sandbox',
            '--disable-dev-shm-usage',
            '--allow-file-access-from-files',
            '--disable-web-security',
            '--font-render-hinting=none',
        ],
    });

    const qaSlides = [];
    const renderedSlideDocs = [];

    try {
        const context = await browser.newContext({
            viewport: { width, height },
            deviceScaleFactor: scale,
        });
        const page = await context.newPage();

        for (let idx = 0; idx < slidesHtml.length; idx++) {
            const slideItem = slidesHtml[idx];
            const bodyHtml = typeof slideItem === 'string' ? slideItem : String(slideItem.html || '');
            const slideCss = typeof slideItem === 'object' && slideItem?.css ? String(slideItem.css) : '';
            const isRtl = /[\u0591-\u07FF\uFB1D-\uFDFD\uFE70-\uFEFC]/.test(bodyHtml.replace(/<[^>]+>/g, ''));
            const fullDoc = `<!DOCTYPE html>
<html${isRtl ? ' dir="rtl"' : ''}>
<head>
<meta charset="utf-8" />
<style>
  @font-face { font-family: 'Inter'; src: local('Inter'), url('file:///opt/carousel-fonts/Inter-Variable.ttf') format('truetype'); font-weight: 100 900; }
  @font-face { font-family: 'Playfair Display'; src: local('Playfair Display'), url('file:///opt/carousel-fonts/PlayfairDisplay-Variable.ttf') format('truetype'); font-weight: 400 900; }
  @font-face { font-family: 'Caveat'; src: local('Caveat'), url('file:///opt/carousel-fonts/Caveat-Variable.ttf') format('truetype'); font-weight: 400 700; }
  @font-face { font-family: 'Space Grotesk'; src: local('Space Grotesk'), url('file:///opt/carousel-fonts/SpaceGrotesk-Variable.ttf') format('truetype'); font-weight: 300 700; }
  @font-face { font-family: 'Plus Jakarta Sans'; src: local('Plus Jakarta Sans'), url('file:///opt/carousel-fonts/PlusJakartaSans-Variable.ttf') format('truetype'); font-weight: 300 800; }
  @font-face { font-family: 'Noto Sans Devanagari'; src: local('Noto Sans Devanagari'), url('file:///opt/carousel-fonts/NotoSansDevanagari-Variable.ttf') format('truetype'); font-weight: 100 900; }
  @font-face { font-family: 'Noto Sans Arabic'; src: local('Noto Sans Arabic'), url('file:///opt/carousel-fonts/NotoSansArabic-Variable.ttf') format('truetype'); font-weight: 100 900; }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body { width: ${width}px; height: ${height}px; overflow: hidden; background: #ffffff; -webkit-font-smoothing: antialiased; font-family: 'Inter', 'Plus Jakarta Sans', 'Noto Sans Devanagari', 'Noto Sans Arabic', sans-serif; }
  .slide-root { width: ${width}px; height: ${height}px; position: relative; overflow: hidden; }
  ${globalCss}
  ${slideCss}
</style>
</head>
<body>${bodyHtml.includes('slide-root') ? bodyHtml : `<div class="slide-root">${bodyHtml}</div>`}</body>
</html>`;

            await page.setViewportSize({ width, height });
            const slideHtmlFile = path.join('/tmp', `_carousel_slide_${idx}.html`);
            fs.writeFileSync(slideHtmlFile, fullDoc, 'utf8');
            await page.goto(`file://${slideHtmlFile}`, { waitUntil: 'load', timeout: 20_000 }).catch(async () => {
                await page.goto(`file://${slideHtmlFile}`, { waitUntil: 'domcontentloaded', timeout: 15_000 });
            });
            await page.evaluate(() => document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve());
            await page.evaluate(async () => {
                const imgs = Array.from(document.querySelectorAll('img'));
                await Promise.all(imgs.map((img) => {
                    if (img.complete) return Promise.resolve();
                    return new Promise((res) => {
                        const timer = setTimeout(res, 6000);
                        img.addEventListener('load', () => { clearTimeout(timer); res(); }, { once: true });
                        img.addEventListener('error', () => { clearTimeout(timer); res(); }, { once: true });
                    });
                }));
            });

            let qa = await auditSlideDom(page, width, height);
            let repaired = false;
            if (qa.overflowX || qa.overflowY) {
                await applyAutoOverflowRepair(page);
                qa = await auditSlideDom(page, width, height);
                repaired = true;
            }

            const fileName = `slide-${String(idx + 1).padStart(2, '0')}.png`;
            const outFile = path.join(outDir, fileName);
            await page.screenshot({ path: outFile, type: 'png', fullPage: false });
            qaSlides.push({ index: idx, fileName, repaired, ...qa });
            renderedSlideDocs.push({ bodyHtml, slideCss });
        }

        // Optional panoramic 2-slide seamless spreads (cuts cleanly into 2 consecutive slides)
        for (const spread of panoramicPairs) {
            const leftIndex = Number(spread?.leftIndex);
            const spreadHtml = String(spread?.html || '');
            if (!Number.isInteger(leftIndex) || leftIndex < 0 || leftIndex + 1 >= slidesHtml.length || !spreadHtml) continue;
            const panoPage = await context.newPage();
            await panoPage.setViewportSize({ width: width * 2, height });
            const panoDoc = `<!DOCTYPE html><html><head><meta charset="utf-8" /><style>
              @font-face { font-family: 'Inter'; src: local('Inter'), url('file:///opt/carousel-fonts/Inter-Variable.ttf') format('truetype'); font-weight: 100 900; }
              @font-face { font-family: 'Caveat'; src: local('Caveat'), url('file:///opt/carousel-fonts/Caveat-Variable.ttf') format('truetype'); font-weight: 400 700; }
              * { box-sizing: border-box; margin: 0; padding: 0; }
              html, body { width: ${width * 2}px; height: ${height}px; overflow: hidden; }
              ${globalCss}
              ${String(spread?.css || '')}
            </style></head><body>${spreadHtml}</body></html>`;
            const panoHtmlFile = path.join('/tmp', `_carousel_pano_${leftIndex}.html`);
            fs.writeFileSync(panoHtmlFile, panoDoc, 'utf8');
            await panoPage.goto(`file://${panoHtmlFile}`, { waitUntil: 'load', timeout: 20_000 }).catch(async () => {
                await panoPage.goto(`file://${panoHtmlFile}`, { waitUntil: 'domcontentloaded', timeout: 15_000 });
            });
            await panoPage.evaluate(() => document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve());
            await panoPage.screenshot({
                path: path.join(outDir, `slide-${String(leftIndex + 1).padStart(2, '0')}.png`),
                clip: { x: 0, y: 0, width, height },
            });
            await panoPage.screenshot({
                path: path.join(outDir, `slide-${String(leftIndex + 2).padStart(2, '0')}.png`),
                clip: { x: width, y: 0, width, height },
            });
            await panoPage.close();
        }

        // Render unflattened multi-page vector-text LinkedIn PDF in single continuous print document
        const pdfPage = await browser.newPage();
        const combinedPlain = renderedSlideDocs.map((d) => d.bodyHtml.replace(/<[^>]+>/g, '')).join(' ');
        const pdfRtl = /[\u0591-\u07FF\uFB1D-\uFDFD\uFE70-\uFEFC]/.test(combinedPlain);
        const combinedPdfDoc = `<!DOCTYPE html><html${pdfRtl ? ' dir="rtl"' : ''}><head><meta charset="utf-8" /><style>
          @page { size: ${width}px ${height}px; margin: 0; }
          @font-face { font-family: 'Inter'; src: local('Inter'), url('file:///opt/carousel-fonts/Inter-Variable.ttf') format('truetype'); font-weight: 100 900; }
          @font-face { font-family: 'Playfair Display'; src: local('Playfair Display'), url('file:///opt/carousel-fonts/PlayfairDisplay-Variable.ttf') format('truetype'); font-weight: 400 900; }
          @font-face { font-family: 'Caveat'; src: local('Caveat'), url('file:///opt/carousel-fonts/Caveat-Variable.ttf') format('truetype'); font-weight: 400 700; }
          @font-face { font-family: 'Space Grotesk'; src: local('Space Grotesk'), url('file:///opt/carousel-fonts/SpaceGrotesk-Variable.ttf') format('truetype'); font-weight: 300 700; }
          @font-face { font-family: 'Plus Jakarta Sans'; src: local('Plus Jakarta Sans'), url('file:///opt/carousel-fonts/PlusJakartaSans-Variable.ttf') format('truetype'); font-weight: 300 800; }
          @font-face { font-family: 'Noto Sans Devanagari'; src: local('Noto Sans Devanagari'), url('file:///opt/carousel-fonts/NotoSansDevanagari-Variable.ttf') format('truetype'); font-weight: 100 900; }
          @font-face { font-family: 'Noto Sans Arabic'; src: local('Noto Sans Arabic'), url('file:///opt/carousel-fonts/NotoSansArabic-Variable.ttf') format('truetype'); font-weight: 100 900; }
          * { box-sizing: border-box; margin: 0; padding: 0; -webkit-print-color-adjust: exact !important; print-color-adjust: exact !important; }
          html, body { width: ${width}px; background: #ffffff; font-family: 'Inter', 'Plus Jakarta Sans', 'Noto Sans Devanagari', 'Noto Sans Arabic', sans-serif; }
          .pdf-page { width: ${width}px; height: ${height}px; position: relative; overflow: hidden; page-break-after: always; }
          .pdf-page:last-child { page-break-after: auto; }
          .slide-root { width: ${width}px; height: ${height}px; position: relative; overflow: hidden; }
          ${globalCss}
          ${renderedSlideDocs.map((d, i) => `.pdf-page-${i} { }\n${d.slideCss}`).join('\n')}
        </style></head><body>${renderedSlideDocs.map((d, i) => `<section class="pdf-page pdf-page-${i}">${d.bodyHtml.includes('slide-root') ? d.bodyHtml : `<div class="slide-root">${d.bodyHtml}</div>`}</section>`).join('')}</body></html>`;

        await pdfPage.setViewportSize({ width, height });
        const pdfHtmlFile = path.join('/tmp', `_carousel_pdf.html`);
        fs.writeFileSync(pdfHtmlFile, combinedPdfDoc, 'utf8');
        await pdfPage.goto(`file://${pdfHtmlFile}`, { waitUntil: 'load', timeout: 25_000 }).catch(async () => {
            await pdfPage.goto(`file://${pdfHtmlFile}`, { waitUntil: 'domcontentloaded', timeout: 15_000 });
        });
        await pdfPage.evaluate(() => document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve());
        await pdfPage.pdf({
            path: path.join(outDir, 'carousel.pdf'),
            width: `${width}px`,
            height: `${height}px`,
            printBackground: true,
            preferCSSPageSize: true,
            margin: { top: '0px', right: '0px', bottom: '0px', left: '0px' },
        });
        await pdfPage.close();
    } finally {
        await browser.close();
    }

    const report = {
        width,
        height,
        scale,
        slideCount: qaSlides.length,
        pdfGenerated: fs.existsSync(path.join(outDir, 'carousel.pdf')),
        hasFailures: qaSlides.some((s) => s.overflowX || s.overflowY || s.contrastFailCount > 0 || s.brokenImageCount > 0),
        slides: qaSlides,
    };
    fs.writeFileSync(path.join(outDir, 'qa-report.json'), JSON.stringify(report, null, 2));
    console.log(JSON.stringify(report));
}

main().catch((err) => {
    console.error('[render-carousel-deck] failed:', err?.stack || err);
    process.exit(1);
});
