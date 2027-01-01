import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const distDir = path.resolve(__dirname, '../dist');

const EXPECTED_HTML_PAGES = [
  'index.html',
  'features.html',
  'blog.html',
  'about.html',
  'contact.html',
  'privacy.html',
  'terms.html',
  '404.html',
  'blog/how-to-create-2d-animated-reels-on-android.html',
  'blog/creator-two-project-social-workspace-architecture.html',
  'blog/all-in-one-mobile-video-workflow-vs-6-apps.html',
  'blog/word-level-captions-audio-cleaning-workflow.html',
  'blog/ai-content-calendar-for-solo-creators.html',
];

const EXPECTED_SITEMAP_URLS = [
  'https://trimqa.com/',
  'https://trimqa.com/features',
  'https://trimqa.com/blog',
  'https://trimqa.com/about',
  'https://trimqa.com/contact',
  'https://trimqa.com/privacy',
  'https://trimqa.com/terms',
  'https://trimqa.com/blog/how-to-create-2d-animated-reels-on-android',
  'https://trimqa.com/blog/creator-two-project-social-workspace-architecture',
  'https://trimqa.com/blog/all-in-one-mobile-video-workflow-vs-6-apps',
  'https://trimqa.com/blog/word-level-captions-audio-cleaning-workflow',
  'https://trimqa.com/blog/ai-content-calendar-for-solo-creators',
];

const EXPECTED_STATIC_ASSETS = [
  '_headers',
  'robots.txt',
  'sitemap-index.xml',
  'sitemap-0.xml',
  'llms.txt',
  'llms-full.txt',
  'pricing.md',
  'features.md',
  '.well-known/ai-catalog.json',
  'site.webmanifest',
  'favicon.ico',
  'favicon-16x16.png',
  'favicon-32x32.png',
  'favicon-48x48.png',
  'favicon-192x192.png',
  'favicon-512x512.png',
  'apple-touch-icon.png',
  'og-image.png',
  'logo.svg',
];

const BANNED_AI_TELLS = [
  /\bit['’]s not just\b/i,
  /\bsay goodbye to\b/i,
  /\bunlock the power of\b/i,
  /\btake it to the next level\b/i,
  /\bin today['’]s fast-paced\b/i,
  /\bstreamline your\b/i,
];

let failures = 0;
function check(cond, msg) {
  if (!cond) {
    failures++;
    console.error('FAIL:', msg);
  } else {
    console.log('PASS:', msg);
  }
}

for (const asset of EXPECTED_STATIC_ASSETS) {
  const full = path.join(distDir, asset);
  check(fs.existsSync(full) && fs.statSync(full).size > 0, `Static discovery/asset exists: ${asset}`);
}

const seenTitles = new Set();
const seenDescriptions = new Set();
const htmlCache = new Map();

function resolveDistTarget(urlPath) {
  const [pathname, hash] = urlPath.split('#');
  if (pathname === '/' || pathname === '') {
    return { file: path.join(distDir, 'index.html'), hash };
  }
  const clean = pathname.replace(/^\/+|\/+$/g, '');
  const candidates = [
    path.join(distDir, clean),
    path.join(distDir, `${clean}.html`),
    path.join(distDir, clean, 'index.html'),
  ];
  const file = candidates.find((c) => fs.existsSync(c) && fs.statSync(c).isFile()) || null;
  return { file, hash };
}

for (const rel of EXPECTED_HTML_PAGES) {
  const direct = path.join(distDir, rel);
  const alt = path.join(distDir, rel.replace(/\.html$/, '/index.html'));
  const target = fs.existsSync(direct) ? direct : alt;
  check(fs.existsSync(target), `HTML page generated: ${rel}`);
  if (!fs.existsSync(target)) continue;

  const html = fs.readFileSync(target, 'utf8');
  htmlCache.set(target, html);

  const titleMatch = html.match(/<title>([^<]+)<\/title>/i);
  const title = titleMatch ? titleMatch[1].trim() : '';
  check(title.length >= 10 && !seenTitles.has(title), `Unique <title> on ${rel}`);
  seenTitles.add(title);

  const descMatch = html.match(/<meta\s+name="description"\s+content="([^"]{30,})"/i);
  const desc = descMatch ? descMatch[1].trim() : '';
  check(desc.length >= 30 && !seenDescriptions.has(desc), `Unique meta description on ${rel}`);
  seenDescriptions.add(desc);

  check(/<link\s+rel="canonical"\s+href="https:\/\/trimqa\.com/i.test(html), `Canonical URL present on ${rel}`);
  check(/<meta\s+property="og:image:width"\s+content="1200"/i.test(html), `og:image:width present on ${rel}`);
  check(/<meta\s+property="og:image:height"\s+content="630"/i.test(html), `og:image:height present on ${rel}`);
  check(/<meta\s+property="og:image:alt"\s+content="[^"]+"/i.test(html), `og:image:alt present on ${rel}`);

  const h1Count = (html.match(/<h1[\s>]/gi) || []).length;
  check(h1Count === 1, `Exactly 1 <h1> on ${rel} (found ${h1Count})`);

  const imgTags = [...html.matchAll(/<img\b[^>]*>/gi)].map((m) => m[0]);
  for (const img of imgTags) {
    check(/\balt="[^"]+"/i.test(img), `Image has alt text on ${rel}`);
    check(/\bwidth="\d+"/i.test(img) && /\bheight="\d+"/i.test(img), `Image has width/height on ${rel}`);
  }

  for (const pattern of BANNED_AI_TELLS) {
    check(!pattern.test(html), `No AI-tell pattern (${pattern}) on ${rel}`);
  }

  const ldMatches = [...html.matchAll(/<script\s+type="application\/ld\+json">([\s\S]*?)<\/script>/gi)];
  if (rel !== '404.html') {
    check(ldMatches.length >= 1, `JSON-LD present on ${rel}`);
    for (const m of ldMatches) {
      try {
        const parsed = JSON.parse(m[1]);
        check(Boolean(parsed['@graph'] || parsed['@type']), `Valid JSON-LD @graph/@type on ${rel}`);
      } catch (e) {
        check(false, `JSON-LD parse failed on ${rel}: ${e.message}`);
      }
    }
    check(!html.includes('content="noindex'), `Indexable robots directive on ${rel}`);
    check(html.includes('com.workspace180.social_studio_mobile'), `Play Store link present on ${rel}`);
  } else {
    check(html.includes('content="noindex, nofollow"'), `404 page marked noindex`);
    check(ldMatches.length === 0, `404 page omits structured JSON-LD`);
  }
}

// Verify all internal <a href="/..."> and fragment anchors across every built page
for (const [pageFile, html] of htmlCache.entries()) {
  const rel = path.relative(distDir, pageFile);
  const hrefs = [...html.matchAll(/<a\b[^>]*\bhref="(\/[^"]*)"/gi)].map((m) => m[1]);
  for (const href of hrefs) {
    const resolved = resolveDistTarget(href);
    check(Boolean(resolved.file), `Internal link target exists: "${href}" (linked from ${rel})`);
    if (resolved.file && resolved.hash && resolved.file.endsWith('.html')) {
      const targetHtml = htmlCache.get(resolved.file) || fs.readFileSync(resolved.file, 'utf8');
      const hasAnchor = new RegExp(`\\bid=["']${resolved.hash.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}["']`, 'i').test(targetHtml);
      check(hasAnchor, `Anchor "#${resolved.hash}" exists in target for "${href}" (from ${rel})`);
    }
  }
}

const sitemapXml = fs.readFileSync(path.join(distDir, 'sitemap-0.xml'), 'utf8');
for (const url of EXPECTED_SITEMAP_URLS) {
  check(sitemapXml.includes(`<loc>${url}</loc>`), `Sitemap contains ${url}`);
}
check(!sitemapXml.includes('/404'), 'Sitemap excludes /404');

const robots = fs.readFileSync(path.join(distDir, 'robots.txt'), 'utf8');
for (const bot of ['Googlebot', 'Bingbot', 'OAI-SearchBot', 'GPTBot', 'ClaudeBot', 'PerplexityBot', 'Google-Extended']) {
  check(robots.includes(bot), `robots.txt explicitly allows ${bot}`);
}

const aiCatalog = JSON.parse(fs.readFileSync(path.join(distDir, '.well-known/ai-catalog.json'), 'utf8'));
check(
  aiCatalog.pricing?.amount === 1499 &&
    aiCatalog.pricing?.trialDays === 2 &&
    aiCatalog.pricing?.maxProjectsPerAccount === 2 &&
    aiCatalog.pricing?.extraProjectAmount === 650,
  'ai-catalog.json pricing (1499 / 2-day AutoPay trial) & 2-project + ₹650 extra parity',
);

for (const rel of ['index.html', 'pricing.md', 'llms.txt', 'llms-full.txt']) {
  const txt = fs.readFileSync(path.join(distDir, rel), 'utf8');
  check(!/Auto-Clipper/i.test(txt), `${rel} excludes retired Auto-Clipper copy`);
  check(!/3-day free trial|₹500|₹1,000|₹1,500/.test(txt), `${rel} uses current 48-hour trial & ₹499/₹999/₹1,499 pricing`);
}

const ogSize = fs.statSync(path.join(distDir, 'og-image.png')).size;
check(ogSize > 10_000, `High-DPI og-image.png size valid (${ogSize} bytes)`);

if (failures > 0) {
  console.error(`\nSEO verification failed with ${failures} issue(s).`);
  process.exit(1);
}
console.log(`\nALL SEO, AI-AGENT DISCOVERY, ANCHOR, SITEMAP & HTML CHECKS PASSED (${EXPECTED_HTML_PAGES.length} pages, ${EXPECTED_STATIC_ASSETS.length} assets).`);
