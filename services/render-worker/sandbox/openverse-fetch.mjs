#!/usr/bin/env node
/**
 * Zero-key Openverse CC0 / CC-BY media fetcher for sandbox CLI agents.
 * Saves verified Creative Commons images/audio and attribution manifest into public/stock/.
 *
 * Usage:
 *   openverse-fetch --kind image --query "minimalist desk workspace" --limit 3 --out-dir /workspace/project/public/stock
 *   openverse-fetch --kind audio --query "ambient piano" --limit 2 --out-dir /workspace/project/public/stock
 */
import fs from 'node:fs';
import path from 'node:path';

export function isCommercialAllowedLicense(license) {
  const lower = String(license || '').toLowerCase();
  if (!lower || lower.includes('nc') || lower.includes('sampling')) return false;
  return ['cc0', 'pdm', 'by', 'by-sa'].some((tag) => lower === tag || lower.includes(`/${tag}`));
}

export function normalizeOpenverseResults(data, kind = 'image', limit = 4) {
  const rows = Array.isArray(data?.results) ? data.results : [];
  const items = [];
  for (const r of rows) {
    const url = String(r?.url || '').trim();
    if (!url.startsWith('https://')) continue;
    const license = String(r?.license || '').toUpperCase();
    if (!isCommercialAllowedLicense(r?.license_url || r?.license)) continue;
    const creator = String(r?.creator || 'Openverse contributor').trim();
    const title = String(r?.title || `Openverse ${r?.id || items.length + 1}`).trim();
    items.push({
      id: `openverse_${r?.id || items.length + 1}`,
      provider: 'openverse',
      kind,
      title,
      url,
      thumbnailUrl: typeof r?.thumbnail === 'string' && r.thumbnail.startsWith('https://') ? r.thumbnail : url,
      license,
      creditRequired: !/cc0|pdm/i.test(license),
      attribution: `${title} by ${creator} (${license}) via Openverse`,
      sourcePage: r?.foreign_landing_url || `https://openverse.org/${kind}/${r?.id || ''}`,
      durationSec: r?.duration ? Math.round(Number(r.duration) / 1000) : undefined,
      width: Number(r?.width || 0) || undefined,
      height: Number(r?.height || 0) || undefined,
    });
    if (items.length >= limit) break;
  }
  return items;
}

export async function fetchOpenverseAssets(opts = {}) {
  const kind = opts.kind === 'audio' ? 'audio' : 'image';
  const query = String(opts.query || '').trim();
  if (!query) throw new Error('--query is required');
  const limit = Math.max(1, Math.min(8, Number(opts.limit || 3)));
  const outDir = path.resolve(opts.outDir || '/workspace/project/public/stock');
  const subDir = kind === 'audio' ? 'audio' : 'images';
  const targetDir = path.join(outDir, subDir);
  fs.mkdirSync(targetDir, { recursive: true });

  const endpoint = kind === 'audio' ? 'audio' : 'images';
  const params = new URLSearchParams({
    q: query,
    page_size: String(limit * 3),
    license_type: 'commercial',
  });
  const fetchImpl = opts.fetchImpl || fetch;
  const searchUrl = `https://api.openverse.org/v1/${endpoint}/?${params.toString()}`;
  const res = await fetchImpl(searchUrl, {
    headers: { 'User-Agent': 'TrimqaStudioAgent/1.0 (+https://trimqa.com)' },
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) {
    throw new Error(`Openverse search failed: HTTP ${res.status}`);
  }
  const data = await res.json();
  const candidates = normalizeOpenverseResults(data, kind, limit);
  const downloaded = [];

  for (let i = 0; i < candidates.length; i++) {
    const item = candidates[i];
    try {
      const dl = await fetchImpl(item.url, { signal: AbortSignal.timeout(12_000) });
      if (!dl.ok) continue;
      const buf = Buffer.from(await dl.arrayBuffer());
      if (buf.length < 256) continue;
      const extMatch = item.url.split('?')[0].match(/\.(jpg|jpeg|png|webp|mp3|wav|ogg|m4a)$/i);
      const ext = extMatch ? extMatch[0].toLowerCase() : kind === 'audio' ? '.mp3' : '.jpg';
      const fileName = `openverse_${i + 1}_${item.id.replace(/[^a-z0-9_-]/gi, '')}${ext}`;
      const localPath = path.join(targetDir, fileName);
      fs.writeFileSync(localPath, buf);
      downloaded.push({
        ...item,
        localPath,
        staticFilePath: `stock/${subDir}/${fileName}`,
      });
    } catch {
      // Skip unreachable media item cleanly
    }
  }

  const manifestPath = path.join(outDir, 'openverse_manifest.json');
  fs.writeFileSync(manifestPath, JSON.stringify({ query, kind, items: downloaded }, null, 2), 'utf8');
  return { query, kind, count: downloaded.length, manifestPath, items: downloaded };
}

function argVal(args, name, fallback = '') {
  const idx = args.indexOf(`--${name}`);
  return idx !== -1 && args[idx + 1] ? args[idx + 1] : fallback;
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith('openverse-fetch.mjs')) {
  const args = process.argv.slice(2);
  if (args.includes('--help') || !argVal(args, 'query')) {
    console.log('Usage: openverse-fetch --query "<search terms>" [--kind image|audio] [--limit 3] [--out-dir /workspace/project/public/stock]');
    process.exit(args.includes('--help') ? 0 : 2);
  }
  fetchOpenverseAssets({
    query: argVal(args, 'query'),
    kind: argVal(args, 'kind', 'image'),
    limit: Number(argVal(args, 'limit', '3')),
    outDir: argVal(args, 'out-dir', '/workspace/project/public/stock'),
  })
    .then((r) => console.log(JSON.stringify(r, null, 2)))
    .catch((err) => {
      console.error(err?.message || err);
      process.exit(1);
    });
}
