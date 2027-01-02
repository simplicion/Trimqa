/**
 * Compiled @trimqa/carousel-runtime:
 * Faithful HTML/CSS layout renderers for ALL 10 Official Flagship Archetypes + custom_html slot compiler.
 * Used identically inside the sandbox, Fast-Path deterministic engine, and fallback safety net
 * so zero official/custom templates ever degrade to a generic #0b0f19 box.
 */

export function escapeCarouselHtml(raw) {
    return String(raw || '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;');
}

export function renderInlineCarouselIcon(name, color, size = 26) {
    const common = `width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="${color}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"`;
    switch (name) {
        case 'sparkles':
            return `<svg ${common}><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3z"/><path d="M19 3v4M21 5h-4"/></svg>`;
        case 'target':
            return `<svg ${common}><circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1.5"/></svg>`;
        case 'layers':
            return `<svg ${common}><polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/></svg>`;
        case 'chart':
            return `<svg ${common}><path d="M3 3v18h18"/><rect x="7" y="10" width="3" height="7" rx="1"/><rect x="12" y="6" width="3" height="11" rx="1"/><rect x="17" y="13" width="3" height="4" rx="1"/></svg>`;
        case 'check':
            return `<svg ${common}><polyline points="20 6 9 17 4 12"/></svg>`;
        case 'arrow':
        default:
            return `<svg ${common}><line x1="5" y1="12" x2="19" y2="12"/><polyline points="12 5 19 12 12 19"/></svg>`;
    }
}

function highlightPhraseHtml(headline, phrase, hlClass) {
    const safeHead = escapeCarouselHtml(headline);
    const safePhrase = escapeCarouselHtml(phrase);
    if (!safePhrase || !safeHead.toLowerCase().includes(safePhrase.toLowerCase())) return safeHead;
    const idx = safeHead.toLowerCase().indexOf(safePhrase.toLowerCase());
    return `${safeHead.slice(0, idx)}<span class="${hlClass}">${safeHead.slice(idx, idx + safePhrase.length)}</span>${safeHead.slice(idx + safePhrase.length)}`;
}

function pickHex(val, fallback) {
    return typeof val === 'string' && /^#[0-9A-Fa-f]{6}$/.test(val.trim()) ? val.trim().toUpperCase() : fallback;
}

export function buildCompiledCarouselDeck({
    archetypeKey = 'editorial_bold',
    slideCount = 6,
    format = 'portrait',
    brandName = 'Trimqa',
    handle = '@trimqa',
    tokens = {},
    accentColor = '#311B92',
    secondaryColor = '#B8EB48',
    stockAssets = [],
    usePanoramic = false,
    planSlides = [],
    customHtmlTemplate = null,
    customCssTemplate = null,
} = {}) {
    const W = 1080;
    const H = format === 'square' ? 1080 : 1350;
    const count = Math.max(2, Math.min(12, Number(slideCount || 6)));
    const accent = pickHex(tokens.accentHex || tokens.accent, accentColor);
    const lime = pickHex(tokens.secondaryHex || tokens.secondary, secondaryColor);
    const bgHex = pickHex(tokens.bgHex || tokens.bg, '#FAF8F5');
    const surfaceHex = pickHex(tokens.surfaceHex || tokens.surface, '#FFFFFF');
    const textHex = pickHex(tokens.textHex || tokens.text, '#111827');
    const brand = escapeCarouselHtml(brandName || 'Trimqa');
    const cleanHandle = escapeCarouselHtml(handle || '@trimqa');

    if (archetypeKey === 'custom_html' && customHtmlTemplate && String(customHtmlTemplate).includes('{{')) {
        const globalCss = String(customCssTemplate || `
          .slide-root { background:${bgHex}; color:${textHex}; padding:64px; font-family:'Plus Jakarta Sans','Inter',sans-serif; display:flex; flex-direction:column; justify-content:space-between; }
          .custom-card { background:${surfaceHex}; border-radius:28px; padding:42px; border:2px solid ${accent}22; }
        `);
        const slides = Array.from({ length: count }, (_, i) => {
            const sp = planSlides[i] || { headline: `Slide ${i + 1}`, body: '', bullets: [], role: 'deep_dive', iconName: 'sparkles' };
            const asset = stockAssets.length > 0 ? stockAssets[i % stockAssets.length] : null;
            const imgSrc = asset?.containerPath ? `file://${asset.containerPath}` : '';
            const bulletsHtml = Array.isArray(sp.bullets) && sp.bullets.length
                ? `<ul style="margin-top:16px;padding-left:28px;font-size:24px;line-height:1.45;">${sp.bullets.slice(0, 4).map((b) => `<li>${escapeCarouselHtml(b)}</li>`).join('')}</ul>`
                : '';
            let html = String(customHtmlTemplate)
                .replace(/\{\{HEADLINE\}\}/g, escapeCarouselHtml(sp.headline))
                .replace(/\{\{BODY\}\}/g, escapeCarouselHtml(sp.body))
                .replace(/\{\{BULLETS\}\}/g, bulletsHtml)
                .replace(/\{\{EYEBROW\}\}/g, `${i + 1} / ${count}`)
                .replace(/\{\{BRAND\}\}/g, brand)
                .replace(/\{\{HANDLE\}\}/g, cleanHandle)
                .replace(/\{\{CTA\}\}/g, i === count - 1 ? 'Save & Share' : 'Swipe ->')
                .replace(/\{\{IMAGE\}\}/g, imgSrc);
            if (!String(customHtmlTemplate).includes('{{BULLETS}}') && bulletsHtml) {
                html = html.includes('</div>') ? html.replace(/<\/div>\s*$/, `${bulletsHtml}</div>`) : `${html}${bulletsHtml}`;
            }
            return { html, headline: sp.headline, body: sp.body, ctaLabel: i === count - 1 ? 'Save' : 'Swipe ->', layout: sp.role || 'custom' };
        });
        return { globalCss, slides, panoramicSpreads: [] };
    }

    const cssByArchetype = {
        editorial_bold: `
          .slide-root { background:${bgHex}; color:${textHex}; padding:66px; font-family:'Inter',sans-serif; display:flex; flex-direction:column; justify-content:space-between; }
          .ed-top { display:flex; justify-content:space-between; align-items:center; border-bottom:2px solid #E5E0D8; padding-bottom:20px; font-size:22px; font-weight:700; letter-spacing:0.06em; color:${accent}; }
          .ed-h1 { font-family:'Playfair Display',serif; font-size:74px; line-height:1.05; color:${textHex}; font-weight:800; }
          .ed-hl { color:${pickHex(tokens.secondaryHex || tokens.secondary || accentColor, '#2563EB')}; font-style:italic; }
          .ed-card { background:${surfaceHex}; border:1px solid #E5E0D8; border-radius:26px; padding:38px; box-shadow:0 12px 30px rgba(17,24,39,0.05); }
          .ed-body { font-size:30px; line-height:1.5; color:${textHex}; opacity:0.88; }
          .ed-foot { display:flex; justify-content:space-between; align-items:center; font-size:22px; font-weight:700; color:${accent}; border-top:2px solid #E5E0D8; padding-top:20px; }
        `,
        tweet_thread_cards: `
          .slide-root { background:${pickHex(tokens.bgHex || tokens.bg, '#F1F5F9')}; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; padding:64px; font-family:'Inter',sans-serif; display:flex; align-items:center; justify-content:center; }
          .tw-card { width:100%; background:${pickHex(tokens.surfaceHex || tokens.surface, '#FFFFFF')}; border-radius:36px; padding:54px; border:1px solid #E2E8F0; box-shadow:0 24px 56px rgba(15,23,42,0.08); display:flex; flex-direction:column; gap:28px; }
          .tw-head { display:flex; align-items:center; justify-content:space-between; }
          .tw-user { display:flex; align-items:center; gap:16px; }
          .tw-av { width:68px; height:68px; border-radius:999px; background:${pickHex(tokens.secondaryHex || tokens.secondary || accentColor, '#0284C7')}; color:#FFFFFF; display:flex; align-items:center; justify-content:center; font-size:30px; font-weight:800; }
          .tw-h1 { font-size:52px; font-weight:800; line-height:1.18; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; letter-spacing:-0.02em; }
          .tw-body { font-size:31px; line-height:1.5; color:#334155; }
          .tw-pill { display:inline-block; background:#E0F2FE; color:${pickHex(tokens.accentHex || tokens.accent, '#0369A1')}; padding:10px 22px; border-radius:999px; font-size:21px; font-weight:800; }
        `,
        comparison_split: `
          .slide-root { background:${pickHex(tokens.bgHex || tokens.bg, '#0F172A')}; color:#F8FAFC; padding:58px; font-family:'Space Grotesk','Inter',sans-serif; display:flex; flex-direction:column; justify-content:space-between; }
          .cmp-h1 { font-size:58px; font-weight:800; line-height:1.1; color:#FFFFFF; }
          .cmp-grid { display:grid; grid-template-columns:1fr 1fr; gap:22px; }
          .cmp-bad { background:#1E293B; border:2px solid ${pickHex(tokens.secondaryHex || tokens.secondary, '#EF4444')}66; border-radius:28px; padding:32px; }
          .cmp-good { background:#064E3B; border:2px solid ${pickHex(tokens.accentHex || tokens.accent, '#10B981')}99; border-radius:28px; padding:32px; }
          .cmp-lbl { font-size:22px; font-weight:800; letter-spacing:0.05em; margin-bottom:16px; display:inline-block; padding:6px 16px; border-radius:999px; }
        `,
        stat_impact_cover: `
          .slide-root { background:${pickHex(tokens.bgHex || tokens.bg, '#FFFFFF')}; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; padding:64px; font-family:'Space Grotesk','Inter',sans-serif; display:flex; flex-direction:column; justify-content:space-between; }
          .st-num { font-size:108px; font-weight:800; line-height:1.0; color:${pickHex(tokens.accentHex || tokens.accent, '#0066FF')}; letter-spacing:-0.04em; }
          .st-h1 { font-size:54px; font-weight:800; line-height:1.14; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; }
          .st-card { background:${pickHex(tokens.surfaceHex || tokens.surface, '#F8FAFC')}; border:2px solid #E2E8F0; border-radius:30px; padding:38px; }
          .st-bar-track { height:18px; background:#E2E8F0; border-radius:999px; overflow:hidden; margin-top:20px; }
          .st-bar-fill { height:100%; background:${pickHex(tokens.accentHex || tokens.accent, '#0066FF')}; border-radius:999px; }
        `,
        quote_typographic: `
          .slide-root { background:${pickHex(tokens.bgHex || tokens.bg, '#F5EFE6')}; color:${pickHex(tokens.textHex || tokens.text, '#1F2937')}; padding:72px; font-family:'Playfair Display',serif; display:flex; flex-direction:column; justify-content:space-between; }
          .qt-mark { font-size:132px; line-height:0.7; color:${pickHex(tokens.accentHex || tokens.accent, '#B45309')}; font-weight:900; }
          .qt-card { background:${pickHex(tokens.surfaceHex || tokens.surface, '#FFFDF9')}; border:1px solid #E7DCCB; border-radius:34px; padding:52px; box-shadow:0 18px 40px rgba(31,41,55,0.06); }
          .qt-text { font-size:50px; line-height:1.24; font-weight:700; color:${pickHex(tokens.textHex || tokens.text, '#1F2937')}; }
          .qt-sub { font-family:'Inter',sans-serif; font-size:26px; line-height:1.45; color:#4B5563; margin-top:22px; }
        `,
        checklist_blueprint: `
          .slide-root { background:${pickHex(tokens.bgHex || tokens.bg, '#F8FAFC')}; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; padding:60px; font-family:'Plus Jakarta Sans','Inter',sans-serif; display:flex; flex-direction:column; justify-content:space-between; }
          .ck-badge { display:inline-flex; align-items:center; gap:10px; background:#D1FAE5; color:#065F46; padding:10px 22px; border-radius:999px; font-size:22px; font-weight:800; }
          .ck-h1 { font-size:58px; font-weight:800; line-height:1.1; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; }
          .ck-row { display:flex; align-items:center; gap:18px; background:${pickHex(tokens.surfaceHex || tokens.surface, '#FFFFFF')}; border:2px solid #E2E8F0; border-radius:22px; padding:20px 26px; font-size:26px; font-weight:700; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; }
          .ck-num { width:40px; height:40px; border-radius:12px; background:${pickHex(tokens.accentHex || tokens.accent, '#059669')}; color:#FFFFFF; display:flex; align-items:center; justify-content:center; font-weight:800; font-size:20px; flex-shrink:0; }
        `,
        product_spotlight: `
          .slide-root { background:${pickHex(tokens.bgHex || tokens.bg, '#EFF6FF')}; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; padding:60px; font-family:'Plus Jakarta Sans','Inter',sans-serif; display:flex; flex-direction:column; justify-content:space-between; }
          .pr-pill { display:inline-flex; align-items:center; gap:10px; background:${pickHex(tokens.accentHex || tokens.accent, '#2563EB')}; color:#FFFFFF; padding:10px 22px; border-radius:999px; font-size:21px; font-weight:800; }
          .pr-h1 { font-size:60px; font-weight:800; line-height:1.1; color:${pickHex(tokens.textHex || tokens.text, '#0F172A')}; }
          .pr-card { background:${pickHex(tokens.surfaceHex || tokens.surface, '#FFFFFF')}; border:1px solid #BFDBFE; border-radius:30px; padding:38px; box-shadow:0 20px 44px rgba(37,99,235,0.08); }
        `,
    };

    const effectiveKey = archetypeKey === 'custom_html' ? 'editorial_bold' : archetypeKey;

    if (cssByArchetype[effectiveKey]) {
        const globalCss = `${cssByArchetype[effectiveKey]}\n${customCssTemplate ? String(customCssTemplate) : ''}`.trim();
        const slides = Array.from({ length: count }, (_, i) => {
            const sp = planSlides[i] || { headline: `Slide ${i + 1}`, body: '', bullets: [], role: 'deep_dive', iconName: 'sparkles', highlightPhrase: '' };
            const asset = stockAssets.length > 0 ? stockAssets[i % stockAssets.length] : null;
            const imgTag = asset?.containerPath
                ? `<img src="file://${asset.containerPath}" style="width:100%;height:290px;object-fit:cover;border-radius:22px;display:block;" />`
                : '';
            let html = '';
            if (effectiveKey === 'editorial_bold') {
                html = `<div class="slide-root">
                  <div class="ed-top"><span>${brand}</span><span>0${i + 1} / 0${count}</span></div>
                  <h1 class="ed-h1">${highlightPhraseHtml(sp.headline, sp.highlightPhrase, 'ed-hl')}</h1>
                  <div class="ed-card">
                    ${imgTag}
                    <p class="ed-body" style="${imgTag ? 'margin-top:20px;' : ''}">${escapeCarouselHtml(sp.body)}</p>
                    ${sp.bullets?.length ? `<ul style="margin-top:18px;padding-left:28px;font-size:25px;line-height:1.5;">${sp.bullets.slice(0, 3).map((b) => `<li>${escapeCarouselHtml(b)}</li>`).join('')}</ul>` : ''}
                  </div>
                  <div class="ed-foot"><span>${cleanHandle}</span><span>${i === count - 1 ? 'Save Issue ->' : 'Turn Page ->'}</span></div>
                </div>`;
            } else if (effectiveKey === 'tweet_thread_cards') {
                html = `<div class="slide-root">
                  <div class="tw-card">
                    <div class="tw-head">
                      <div class="tw-user"><div class="tw-av">${escapeCarouselHtml((brandName || 'T').slice(0, 1).toUpperCase())}</div><div><div style="font-size:26px;font-weight:800;">${brand}</div><div style="font-size:21px;color:#64748B;">${cleanHandle}</div></div></div>
                      <span class="tw-pill">${i + 1} / ${count}</span>
                    </div>
                    <h1 class="tw-h1">${escapeCarouselHtml(sp.headline)}</h1>
                    <p class="tw-body">${escapeCarouselHtml(sp.body)}</p>
                    ${sp.bullets?.length ? `<div style="display:flex;flex-direction:column;gap:12px;">${sp.bullets.slice(0, 3).map((b) => `<div style="background:#F8FAFC;border-radius:16px;padding:16px 20px;font-size:24px;font-weight:600;">• ${escapeCarouselHtml(b)}</div>`).join('')}</div>` : ''}
                    ${imgTag}
                  </div>
                </div>`;
            } else if (effectiveKey === 'comparison_split') {
                const leftText = sp.bullets?.[0] || 'Slow manual guesswork and inconsistent quality.';
                const rightText = sp.bullets?.[1] || sp.body || 'Systemized visual workflow with repeatable wins.';
                html = `<div class="slide-root">
                  <div style="display:flex;justify-content:space-between;align-items:center;"><span style="font-size:23px;font-weight:800;color:#94A3B8;">${brand}</span><span style="font-size:22px;font-weight:800;color:#10B981;">${i + 1} / ${count}</span></div>
                  <h1 class="cmp-h1">${escapeCarouselHtml(sp.headline)}</h1>
                  <div class="cmp-grid">
                    <div class="cmp-bad"><span class="cmp-lbl" style="background:#EF444433;color:#FCA5A5;">BEFORE</span><p style="font-size:27px;line-height:1.45;color:#E2E8F0;">${escapeCarouselHtml(leftText)}</p></div>
                    <div class="cmp-good"><span class="cmp-lbl" style="background:#10B98133;color:#6EE7B7;">AFTER</span><p style="font-size:27px;line-height:1.45;color:#FFFFFF;">${escapeCarouselHtml(rightText)}</p></div>
                  </div>
                  <div style="display:flex;justify-content:space-between;font-size:23px;color:#94A3B8;"><span>${cleanHandle}</span><span>${i === count - 1 ? 'Save Comparison' : 'Swipe ->'}</span></div>
                </div>`;
            } else if (effectiveKey === 'stat_impact_cover') {
                const statVal = ['3.2x', '0.8s', '64px', '100%', '2x', '6/6'][i % 6];
                html = `<div class="slide-root">
                  <div style="display:flex;justify-content:space-between;align-items:center;"><span style="font-size:22px;font-weight:800;color:${accent};">DATA BRIEF · ${brand}</span><span style="font-size:22px;font-weight:800;color:#475569;">${i + 1} / ${count}</span></div>
                  <div>
                    <div class="st-num">${statVal}</div>
                    <h1 class="st-h1" style="margin-top:14px;">${escapeCarouselHtml(sp.headline)}</h1>
                  </div>
                  <div class="st-card">
                    <p style="font-size:28px;line-height:1.45;">${escapeCarouselHtml(sp.body)}</p>
                    <div class="st-bar-track"><div class="st-bar-fill" style="width:${60 + ((i * 11) % 36)}%;"></div></div>
                  </div>
                  <div style="display:flex;justify-content:space-between;font-size:22px;font-weight:700;color:#475569;"><span>${cleanHandle}</span><span>${i === count - 1 ? 'Bookmark Data' : 'Next Finding ->'}</span></div>
                </div>`;
            } else if (effectiveKey === 'quote_typographic') {
                html = `<div class="slide-root">
                  <div style="display:flex;justify-content:space-between;font-family:'Inter',sans-serif;font-size:21px;font-weight:800;color:${accent};"><span>${brand}</span><span>${i + 1} / ${count}</span></div>
                  <div class="qt-card">
                    <div class="qt-mark">“</div>
                    <h1 class="qt-text">${escapeCarouselHtml(sp.headline)}</h1>
                    <p class="qt-sub">${escapeCarouselHtml(sp.body)}</p>
                  </div>
                  <div style="display:flex;justify-content:space-between;font-family:'Inter',sans-serif;font-size:22px;font-weight:700;color:#4B5563;"><span>${cleanHandle}</span><span>${i === count - 1 ? 'Save Quote Set' : 'Swipe ->'}</span></div>
                </div>`;
            } else if (effectiveKey === 'checklist_blueprint') {
                const items = sp.bullets?.length ? sp.bullets.slice(0, 4) : [sp.body || 'Verify clear first-second visual focal point.'];
                html = `<div class="slide-root">
                  <div style="display:flex;justify-content:space-between;align-items:center;"><span class="ck-badge">${renderInlineCarouselIcon('check', '#065F46', 22)}<span>STEP 0${i + 1}</span></span><span style="font-size:22px;font-weight:800;color:#475569;">${brand}</span></div>
                  <h1 class="ck-h1">${escapeCarouselHtml(sp.headline)}</h1>
                  <div style="display:flex;flex-direction:column;gap:14px;">${items.map((b, bi) => `<div class="ck-row"><span class="ck-num">${bi + 1}</span><span>${escapeCarouselHtml(b)}</span></div>`).join('')}</div>
                  <div style="display:flex;justify-content:space-between;font-size:22px;font-weight:700;color:#475569;"><span>${cleanHandle}</span><span>${i === count - 1 ? 'Save Checklist' : 'Next Step ->'}</span></div>
                </div>`;
            } else {
                // product_spotlight
                html = `<div class="slide-root">
                  <div style="display:flex;justify-content:space-between;align-items:center;"><span class="pr-pill">${renderInlineCarouselIcon(sp.iconName || 'sparkles', '#FFFFFF', 20)}<span>${brand}</span></span><span style="font-size:22px;font-weight:800;color:#1E40AF;">${i + 1} / ${count}</span></div>
                  <h1 class="pr-h1">${escapeCarouselHtml(sp.headline)}</h1>
                  <div class="pr-card">
                    ${imgTag}
                    <p style="font-size:28px;line-height:1.45;color:#1E293B;${imgTag ? 'margin-top:20px;' : ''}">${escapeCarouselHtml(sp.body)}</p>
                  </div>
                  <div style="display:flex;justify-content:space-between;font-size:22px;font-weight:800;color:#1E40AF;"><span>${cleanHandle}</span><span>${i === count - 1 ? 'Try Today ->' : 'Explore ->'}</span></div>
                </div>`;
            }
            return { html, headline: sp.headline, body: sp.body, ctaLabel: i === count - 1 ? 'Save & Share' : 'Swipe ->', layout: sp.role || 'card' };
        });
        return { globalCss, slides, panoramicSpreads: [] };
    }

    // Legacy 3 Flagship Archetypes (`business_colorblock_cutout`, `scrapbook_collage_panoramic`, `dark_gradient_minimal`) handled identically by caller fallback
    return null;
}
