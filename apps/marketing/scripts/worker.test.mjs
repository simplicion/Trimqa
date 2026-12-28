import assert from 'node:assert/strict';
import test from 'node:test';
import worker from '../src/worker.ts';

test('180workspace.com Cloudflare edge worker serves assetlinks.json and redirects non-app browsers directly to Play Store without any browser screen', async () => {
  const waitPromises = [];
  const ctx = { waitUntil: (p) => waitPromises.push(p) };
  const fakeAssets = {
    async fetch(req) {
      const u = new URL(typeof req === 'string' ? req : req.url);
      if (u.pathname === '/.well-known/assetlinks.json') {
        return new Response('[{"relation":["delegate_permission/common.handle_all_urls"]}]', {
          status: 200,
          headers: { 'Content-Type': 'text/plain' },
        });
      }
      return new Response('Home', { status: 200 });
    },
  };

  // 1. Verified assetlinks.json gets explicit JSON content-type & CORS
  const alRes = await worker.fetch(new Request('https://180workspace.com/.well-known/assetlinks.json'), { ASSETS: fakeAssets }, ctx);
  assert.equal(alRes.status, 200);
  assert.ok((alRes.headers.get('content-type') || '').includes('application/json'));

  // 2. Human browser hitting /s/B434jS1A -> immediate 302 redirect directly to Play Store with referrer
  const origFetch = globalThis.fetch;
  let telemetryPinged = false;
  globalThis.fetch = async (url) => {
    if (String(url).includes('/s/B434jS1A/install')) {
      telemetryPinged = true;
      return new Response('', { status: 302 });
    }
    return new Response('<meta property="og:title" content="Trimqa Video" />', {
      status: 200,
      headers: { 'Content-Type': 'text/html; charset=utf-8' },
    });
  };
  try {
    const mobileRes = await worker.fetch(
      new Request('https://180workspace.com/s/B434jS1A', {
        headers: { 'User-Agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0 Mobile Safari/537.36' },
      }),
      { ASSETS: fakeAssets },
      ctx,
    );
    assert.equal(mobileRes.status, 302);
    assert.equal(
      mobileRes.headers.get('location'),
      'https://play.google.com/store/apps/details?id=com.workspace180.social_studio_mobile&referrer=trimqa_share%3DB434jS1A',
    );
    await Promise.allSettled(waitPromises);
    assert.equal(telemetryPinged, true);

    // 3. WhatsApp link-preview bot gets minimal OG meta HTML
    const botRes = await worker.fetch(
      new Request('https://180workspace.com/s/B434jS1A', {
        headers: { 'User-Agent': 'WhatsApp/2.24.1 N' },
      }),
      { ASSETS: fakeAssets },
      ctx,
    );
    assert.equal(botRes.status, 200);
    assert.ok((await botRes.text()).includes('og:title'));
  } finally {
    globalThis.fetch = origFetch;
  }
});
