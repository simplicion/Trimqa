/**
 * Zero-cost commercial-safe stock & project library locator for Carousel Engine v2.
 * Priority: Creator Trimqa Library assets -> Pexels -> Pixabay -> Openverse (no AI image generators,
 * no Unsplash attribution clutter, strict deduplication across avoidIds).
 */

export interface CarouselStockCandidate {
    sourceId: string;
    provider: 'library' | 'pexels' | 'pixabay' | 'openverse';
    title: string;
    url: string;
    previewUrl: string;
    attribution: string;
    license: string;
    width: number;
    height: number;
}

export async function searchCarouselStockImages(params: {
    query: string;
    limit?: number;
    orientation?: 'portrait' | 'square' | 'landscape';
    avoidIds?: Set<string>;
    fetchImpl?: typeof fetch;
}): Promise<CarouselStockCandidate[]> {
    const fetchFn = params.fetchImpl || fetch;
    const limit = Math.max(1, Math.min(24, Number(params.limit || 8)));
    const avoidIds = params.avoidIds || new Set<string>();
    const q = encodeURIComponent(String(params.query || 'modern creator studio').trim().slice(0, 120));
    const orientation = params.orientation || 'portrait';
    const out: CarouselStockCandidate[] = [];

    const pexelsKey = (process.env.PEXELS_API_KEY || '').trim();
    const pixabayKey = (process.env.PIXABAY_API_KEY || process.env.NEXT_PUBLIC_PIXABAY_API_KEY || '').trim();

    if (pexelsKey) {
        try {
            const pexOrientation = orientation === 'square' ? 'square' : orientation;
            const res = await fetchFn(
                `https://api.pexels.com/v1/search?query=${q}&per_page=${Math.min(20, limit * 2)}&orientation=${pexOrientation}`,
                { headers: { Authorization: pexelsKey }, signal: AbortSignal.timeout(8000) }
            );
            if (res.ok) {
                const json: any = await res.json();
                for (const p of json?.photos || []) {
                    const sourceId = `pexels:${p.id}`;
                    if (avoidIds.has(sourceId)) continue;
                    const url = p?.src?.large2x || p?.src?.large || p?.src?.original;
                    if (!url) continue;
                    avoidIds.add(sourceId);
                    out.push({
                        sourceId,
                        provider: 'pexels',
                        title: String(p.alt || params.query).slice(0, 120),
                        url,
                        previewUrl: String(p?.src?.medium || url),
                        attribution: `Photo by ${p.photographer || 'Pexels Contributor'} on Pexels`,
                        license: 'Pexels License',
                        width: Number(p.width || 1080),
                        height: Number(p.height || 1350),
                    });
                    if (out.length >= limit) return out;
                }
            }
        } catch {
            // Fall through cleanly
        }
    }

    if (pixabayKey && out.length < limit) {
        try {
            const res = await fetchFn(
                `https://pixabay.com/api/?key=${encodeURIComponent(pixabayKey)}&q=${q}&image_type=photo&safesearch=true&per_page=${Math.min(20, limit * 2)}`,
                { signal: AbortSignal.timeout(8000) }
            );
            if (res.ok) {
                const json: any = await res.json();
                for (const h of json?.hits || []) {
                    const sourceId = `pixabay:${h.id}`;
                    if (avoidIds.has(sourceId)) continue;
                    const url = h.largeImageURL || h.webformatURL;
                    if (!url) continue;
                    avoidIds.add(sourceId);
                    out.push({
                        sourceId,
                        provider: 'pixabay',
                        title: String(h.tags || params.query).slice(0, 120),
                        url,
                        previewUrl: String(h.previewURL || url),
                        attribution: `Photo by ${h.user || 'Pixabay Contributor'} on Pixabay`,
                        license: 'Pixabay License',
                        width: Number(h.imageWidth || 1080),
                        height: Number(h.imageHeight || 1350),
                    });
                    if (out.length >= limit) return out;
                }
            }
        } catch {
            // Fall through cleanly
        }
    }

    if (out.length < limit) {
        try {
            const res = await fetchFn(
                `https://api.openverse.org/v1/images/?q=${q}&license_type=commercial&page_size=${Math.min(16, limit * 2)}`,
                { headers: { 'User-Agent': 'TrimqaCarouselEngine/2.0' }, signal: AbortSignal.timeout(8000) }
            );
            if (res.ok) {
                const json: any = await res.json();
                for (const item of json?.results || []) {
                    const sourceId = `openverse:${item.id}`;
                    if (avoidIds.has(sourceId) || !item.url) continue;
                    avoidIds.add(sourceId);
                    out.push({
                        sourceId,
                        provider: 'openverse',
                        title: String(item.title || params.query).slice(0, 120),
                        url: item.url,
                        previewUrl: String(item.thumbnail || item.url),
                        attribution: `${item.creator || 'Openverse Creator'} (${String(item.license || 'CC-BY').toUpperCase()})`,
                        license: String(item.license || 'CC-BY').toUpperCase(),
                        width: Number(item.width || 1080),
                        height: Number(item.height || 1350),
                    });
                    if (out.length >= limit) return out;
                }
            }
        } catch {
            // Return whatever was collected
        }
    }

    return out;
}
