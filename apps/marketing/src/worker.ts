const PLAY_STORE_PACKAGE_ID = 'com.workspace180.social_studio_mobile';
const PLAY_STORE_BASE_URL = `https://play.google.com/store/apps/details?id=${PLAY_STORE_PACKAGE_ID}`;
const CRAWLER_UA_RE =
  /(WhatsApp|facebookexternalhit|Facebot|TelegramBot|Twitterbot|Slackbot|Discordbot|LinkedInBot|vkShare|Pinterest|Googlebot|bingbot|Applebot)/i;
const FALLBACK_ASSET_LINKS_JSON = JSON.stringify(
  [
    {
      relation: ['delegate_permission/common.handle_all_urls'],
      target: {
        namespace: 'android_app',
        package_name: PLAY_STORE_PACKAGE_ID,
        sha256_cert_fingerprints: [
          '33:79:2E:54:8A:5D:29:03:9E:59:14:6F:16:2D:26:D8:6B:44:D9:8B:94:48:27:B2:75:3C:7E:DE:8D:A3:E8:EE',
          'FF:2C:95:36:D7:43:7D:2B:FF:C5:88:D0:D0:6F:BB:68:A6:A7:06:D1:9E:02:83:01:42:C0:52:E2:A9:FD:F3:E3',
        ],
      },
    },
  ],
  null,
  2
);

interface Env {
  ASSETS: { fetch(request: Request | string): Promise<Response> };
}

interface ExecCtx {
  waitUntil(promise: Promise<unknown>): void;
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecCtx): Promise<Response> {
    const url = new URL(request.url);
    const pathname = url.pathname;

    if (pathname === '/.well-known/assetlinks.json') {
      const assetRes = await env.ASSETS.fetch(request).catch(() => null);
      if (assetRes && assetRes.ok) {
        const headers = new Headers(assetRes.headers);
        headers.set('Content-Type', 'application/json; charset=utf-8');
        headers.set('Cache-Control', 'public, max-age=300');
        headers.set('Access-Control-Allow-Origin', '*');
        return new Response(assetRes.body, { status: assetRes.status, headers });
      }
      return new Response(FALLBACK_ASSET_LINKS_JSON, {
        status: 200,
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
          'Cache-Control': 'public, max-age=300',
          'Access-Control-Allow-Origin': '*',
        },
      });
    }

    const match = pathname.match(/^\/(?:s|watch)\/([A-Za-z0-9_-]{4,32})(?:\/install)?\/?$/);
    if (match) {
      const code = match[1];
      const ua = request.headers.get('user-agent') || '';
      const isCrawler = CRAWLER_UA_RE.test(ua);

      if (isCrawler && !pathname.endsWith('/install')) {
        try {
          const ogRes = await fetch(`https://api.180workspace.com/s/${encodeURIComponent(code)}`, {
            headers: { 'User-Agent': ua },
          });
          if (ogRes.ok) {
            return new Response(ogRes.body, {
              status: ogRes.status,
              headers: {
                'Content-Type': ogRes.headers.get('Content-Type') || 'text/html; charset=utf-8',
                'Cache-Control': 'public, max-age=60',
              },
            });
          }
        } catch {
          // Fall through cleanly to Play Store redirect
        }
      }

      if (!isCrawler) {
        ctx.waitUntil(
          fetch(`https://api.180workspace.com/s/${encodeURIComponent(code)}/install`, {
            redirect: 'manual',
          }).catch(() => undefined)
        );
      }

      const playStoreUrl = `${PLAY_STORE_BASE_URL}&referrer=${encodeURIComponent(`trimqa_share=${code}`)}`;
      return Response.redirect(playStoreUrl, 302);
    }

    if (pathname.startsWith('/s') || pathname.startsWith('/watch')) {
      return Response.redirect(PLAY_STORE_BASE_URL, 302);
    }

    return env.ASSETS.fetch(request);
  },
};
