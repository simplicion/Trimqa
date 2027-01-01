/**
 * Studio library cloud + metadata sync. Folders and items (names, folders, calendar-piece links, take order, notes,
 * plus compressed Cloudflare R2 cloud media keys) live in Postgres with a strict 2 GB per-account cloud storage cap.
 *
 * Client-generated ids make every push an idempotent upsert. Ids that already belong to another account are refused,
 * never overwritten. Soft deletes immediately reclaim R2 quota and return keys to purge from R2.
 */
import crypto from 'node:crypto';
import { getOrSetCacheJson, bumpNamespaceVersion, getNamespaceVersion, withAtomicUserTransaction } from '@workspace/db';
import { getDb } from './publishing/http';
import {
    SocialDomainError,
    assertOwnedProjectId,
    assertSameProject,
    notFound,
    requireUserId,
} from './tenant-scope';

export const LIBRARY_QUOTA_BYTES = 2 * 1024 * 1024 * 1024; // 2 GB strict per-account quota
export const MAX_SINGLE_LIBRARY_FILE_BYTES = 300 * 1024 * 1024; // 300 MB max single upload
export const MAX_LIBRARY_MEDIA_DURATION_MS = 605_000; // 10 minutes (+5s container rounding tolerance for Auto-Clipper & Caption Editor)
export const QUEUED_COMPRESSION_STATUSES = ['media_queued', 'queued'] as const;

const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const ITEM_TYPES = ['video', 'image', 'audio', 'note', 'document', 'other'];
const MAX_BATCH = 500;

const VIDEO_EXTS = new Set(['.mp4', '.mov', '.webm', '.mkv', '.m4v', '.3gp', '.avi']);
const IMAGE_EXTS = new Set(['.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg', '.heic', '.heif']);
const AUDIO_EXTS = new Set(['.mp3', '.wav', '.m4a', '.aac', '.ogg', '.flac', '.opus']);
const DOC_EXTS = new Set(['.pdf', '.doc', '.docx', '.txt', '.md', '.csv', '.ppt', '.pptx', '.xls', '.xlsx', '.srt', '.vtt', '.json', '.zip']);

const invalid = (m: string) => new SocialDomainError('VALIDATION_FAILED', 400, m);
const str = (v: unknown, max: number): string | null => (typeof v === 'string' && v.trim() ? v.slice(0, max) : null);
const int = (v: unknown, min = 0, max = Number.MAX_SAFE_INTEGER): number => {
    const n = Number(v);
    return Number.isFinite(n) ? Math.min(max, Math.max(min, Math.round(n))) : min;
};
const id = (v: unknown, what: string): string => {
    if (typeof v !== 'string' || !ID_RE.test(v)) throw invalid(`${what} must be an id of letters, digits, - or _`);
    return v;
};
const optId = (v: unknown, what: string): string | null => (v == null || v === '' ? null : id(v, what));

export interface LibrarySyncInput {
    projectId?: string | null;
    deviceId?: string | null;
    folders?: any[];
    items?: any[];
    deletedFolderIds?: string[];
    deletedItemIds?: string[];
}

export interface LibraryStorageSummary {
    quotaBytes: number;
    usedBytes: number;
    remainingBytes: number;
    assetCount: number;
}

/** BigInt columns are returned as numbers (colour ARGB values and byte sizes fit in a double). */
const plain = (row: any) => (
    row
        ? {
            ...row,
            ...(row.colorValue != null ? { colorValue: Number(row.colorValue) } : {}),
            ...(row.fileSizeBytes != null ? { fileSizeBytes: Number(row.fileSizeBytes) } : {}),
            ...(row.rawSizeBytes != null ? { rawSizeBytes: Number(row.rawSizeBytes) } : {}),
            ...(row.compressedSizeBytes != null ? { compressedSizeBytes: Number(row.compressedSizeBytes) } : {}),
        }
        : row
);

export function classifyLibraryFilename(filename: string): { type: 'video' | 'image' | 'audio' | 'document'; ext: string; safeFilename: string } {
    const raw = String(filename || '').trim();
    const dot = raw.lastIndexOf('.');
    const ext = dot >= 0 ? raw.slice(dot).toLowerCase() : '';
    if (!ext) throw invalid('Uploaded file must include a file extension.');
    let type: 'video' | 'image' | 'audio' | 'document';
    if (VIDEO_EXTS.has(ext)) type = 'video';
    else if (IMAGE_EXTS.has(ext)) type = 'image';
    else if (AUDIO_EXTS.has(ext)) type = 'audio';
    else if (DOC_EXTS.has(ext)) type = 'document';
    else throw invalid(`Unsupported library file extension "${ext}".`);
    const safeFilename = raw.replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 96) || `asset${ext}`;
    return { type, ext, safeFilename };
}

export function requiredAssetsFolderId(userId: string, projectId: string | null | undefined): string {
    const raw = `${userId}:${String(projectId || '').trim()}`;
    return `req_${crypto.createHash('sha1').update(raw).digest('hex').slice(0, 18)}`;
}

function extractLibraryIdsFromRefs(refs: unknown[], userId: string, itemsByUrl?: Map<string, string>): string[] {
    const ids = new Set<string>();
    for (const raw of refs) {
        if (!raw) continue;
        if (typeof raw === 'object') {
            const o = raw as Record<string, any>;
            const nested = [o.id, o.assetId, o.libraryAssetId, o.url, o.r2Url, o.remoteUrl];
            for (const id of extractLibraryIdsFromRefs(nested, userId, itemsByUrl)) ids.add(id);
            continue;
        }
        const s = String(raw).trim();
        if (!s) continue;
        if (ID_RE.test(s) && !s.includes('://') && !s.includes('/')) {
            ids.add(s);
            continue;
        }
        const m = s.match(/library-(?:raw|media)\/([^/]+)\/([^/]+)\//);
        if (m && m[1] === userId && ID_RE.test(m[2])) {
            ids.add(m[2]);
            continue;
        }
        const mapped = itemsByUrl?.get(s);
        if (mapped) ids.add(mapped);
    }
    return Array.from(ids);
}

export class StudioLibraryService {
    private static async requireProject(userId: string, projectId: string | null) {
        if (!projectId) return null;
        return assertOwnedProjectId(getDb() as any, userId, projectId);
    }

    static async getStorageUsage(userId: string): Promise<LibraryStorageSummary> {
        requireUserId(userId);
        const db = getDb() as any;
        const ver = await getNamespaceVersion(`lib:${userId}`);
        return getOrSetCacheJson(
            `lib:usage:v${ver}:${userId}`,
            20,
            async () => {
                // Fast aggregate in Postgres instead of fetching all rows into JS memory
                if (typeof db.studioMediaAsset?.aggregate === 'function') {
                    const baseWhere = {
                        userId,
                        deletedAt: null,
                        OR: [{ r2Key: { not: null } }, { rawR2Key: { not: null } }],
                    };
                    const [withCompressed, rawOnly] = await Promise.all([
                        db.studioMediaAsset.aggregate({
                            where: { ...baseWhere, fileSizeBytes: { gt: BigInt(0) } },
                            _sum: { fileSizeBytes: true },
                            _count: { id: true },
                        }),
                        db.studioMediaAsset.aggregate({
                            where: { ...baseWhere, fileSizeBytes: { lte: BigInt(0) } },
                            _sum: { rawSizeBytes: true },
                            _count: { id: true },
                        }),
                    ]);
                    const usedBytes =
                        Number(withCompressed?._sum?.fileSizeBytes || 0) +
                        Number(rawOnly?._sum?.rawSizeBytes || 0);
                    const assetCount =
                        Number(withCompressed?._count?.id || 0) +
                        Number(rawOnly?._count?.id || 0);
                    return {
                        quotaBytes: LIBRARY_QUOTA_BYTES,
                        usedBytes,
                        remainingBytes: Math.max(0, LIBRARY_QUOTA_BYTES - usedBytes),
                        assetCount,
                    };
                }

                // Fallback for minimal mock DBs in unit tests
                const rows: any[] = await db.studioMediaAsset.findMany({
                    where: { userId, deletedAt: null },
                    select: { fileSizeBytes: true, rawSizeBytes: true, compressionStatus: true, r2Key: true, rawR2Key: true },
                });
                let usedBytes = 0;
                let assetCount = 0;
                for (const r of rows) {
                    if (!r.r2Key && !r.rawR2Key) continue;
                    assetCount += 1;
                    const size = Number(r.fileSizeBytes || 0);
                    const rawSize = Number(r.rawSizeBytes || 0);
                    usedBytes += size > 0 ? size : rawSize;
                }
                return {
                    quotaBytes: LIBRARY_QUOTA_BYTES,
                    usedBytes,
                    remainingBytes: Math.max(0, LIBRARY_QUOTA_BYTES - usedBytes),
                    assetCount,
                };
            },
            { l1CapSec: 3 },
        );
    }

    static async reserveCloudUpload(
        userId: string,
        input: {
            assetId?: string;
            projectId?: string | null;
            folderId?: string | null;
            name?: string;
            filename: string;
            mimeType?: string;
            sizeBytes: number;
            durationMs?: number;
            deviceId?: string | null;
            pieceId?: string | null;
            takeIndex?: number | null;
            tags?: string[];
        },
    ) {
        requireUserId(userId);
        const projectId = await this.requireProject(userId, input.projectId ? String(input.projectId) : null);
        const assetId = input.assetId ? id(input.assetId, 'assetId') : `lib_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
        const folderId = optId(input.folderId, 'folderId');
        const { type, safeFilename } = classifyLibraryFilename(input.filename);
        const sizeBytes = Number(input.sizeBytes || 0);
        if (!Number.isFinite(sizeBytes) || sizeBytes <= 0) throw invalid('File size must be greater than 0.');
        if (sizeBytes > MAX_SINGLE_LIBRARY_FILE_BYTES) {
            throw new SocialDomainError('FILE_TOO_LARGE', 413, 'Single file upload is limited to 300 MB.');
        }

        const durationMs = int(input.durationMs, 0, 24 * 3600_000);
        const pieceId = optId(input.pieceId, 'pieceId');
        const takeIndex = input.takeIndex == null ? null : int(input.takeIndex, 1, 10_000);
        const rawTags = Array.isArray(input.tags)
            ? input.tags
                  .filter((t): t is string => typeof t === 'string')
                  .map((t) => t.trim().slice(0, 60))
                  .filter((t) => t.length > 0 && t !== 'local-only')
                  .slice(0, 29)
            : [];
        const tags = Array.from(new Set([...rawTags, 'cloud-library']));
        if ((type === 'video' || type === 'audio') && durationMs > MAX_LIBRARY_MEDIA_DURATION_MS) {
            throw new SocialDomainError(
                'MEDIA_TOO_LONG',
                413,
                'Maximum video/audio length is 10 minutes (600 seconds).'
            );
        }

        const db = getDb() as any;
        const result = await withAtomicUserTransaction(db, userId, async (txDb) => {
            const foreign = await txDb.studioMediaAsset.findFirst({ where: { id: assetId, NOT: { userId } }, select: { id: true } });
            if (foreign) throw new SocialDomainError('ID_CONFLICT', 409, 'Asset id belongs to another account.');

            const existingOwn = await txDb.studioMediaAsset.findFirst({ where: { id: assetId, userId } });
            if (existingOwn) {
                assertSameProject('Library asset', existingOwn.projectId, projectId);
            }
            if (folderId && typeof txDb.studioMediaFolder?.findFirst === 'function') {
                const targetFolder = await txDb.studioMediaFolder.findFirst({
                    where: { id: folderId, userId, deletedAt: null },
                    select: { id: true, projectId: true },
                });
                if (!targetFolder) throw notFound('Folder');
                assertSameProject('Target folder', targetFolder.projectId, projectId);
            }
            const existingCounted = existingOwn && !existingOwn.deletedAt && (existingOwn.r2Key || existingOwn.rawR2Key)
                ? Number(existingOwn.fileSizeBytes || existingOwn.rawSizeBytes || 0)
                : 0;
            const usageRows: any[] = await txDb.studioMediaAsset.findMany({
                where: { userId, deletedAt: null },
                select: { fileSizeBytes: true, rawSizeBytes: true, r2Key: true, rawR2Key: true },
            });
            let liveUsed = 0;
            let liveCount = 0;
            for (const r of usageRows) {
                if (!r.r2Key && !r.rawR2Key) continue;
                liveCount += 1;
                const s = Number(r.fileSizeBytes || 0);
                liveUsed += s > 0 ? s : Number(r.rawSizeBytes || 0);
            }
            const projectedUsed = Math.max(0, liveUsed - existingCounted) + sizeBytes;
            if (projectedUsed > LIBRARY_QUOTA_BYTES) {
                throw new SocialDomainError(
                    'STORAGE_QUOTA_EXCEEDED',
                    413,
                    '2 GB Library storage limit reached. Delete some files from your Library to upload more.',
                );
            }

            const rawR2Key = `library-raw/${userId}/${assetId}/${safeFilename}`;
            const mimeType = str(input.mimeType, 120) ?? 'application/octet-stream';
            const displayName = str(input.name, 200) ?? safeFilename;
            const deviceId = input.deviceId ? str(input.deviceId, 128) : null;

            const data = {
                projectId,
                folderId,
                name: displayName,
                type,
                durationMs,
                pieceId,
                takeIndex,
                tags,
                fileSizeBytes: BigInt(Math.round(sizeBytes)),
                rawSizeBytes: BigInt(Math.round(sizeBytes)),
                compressedSizeBytes: BigInt(0),
                mimeType,
                rawR2Key,
                r2Key: null as string | null,
                r2Url: null as string | null,
                hlsMasterKey: null as string | null,
                hlsMasterUrl: null as string | null,
                thumbnailKey: null as string | null,
                thumbnailUrl: null as string | null,
                compressionStatus: 'uploading',
                compressionError: null as string | null,
                ...(deviceId ? { deviceId } : {}),
                deletedAt: null,
            };

            const row = existingOwn
                ? await txDb.studioMediaAsset.update({ where: { id: assetId }, data })
                : await txDb.studioMediaAsset.create({ data: { id: assetId, userId, ...data } });

            return {
                asset: plain(row),
                rawR2Key,
                safeFilename,
                mimeType,
                usage: {
                    quotaBytes: LIBRARY_QUOTA_BYTES,
                    usedBytes: projectedUsed,
                    remainingBytes: Math.max(0, LIBRARY_QUOTA_BYTES - projectedUsed),
                    assetCount: liveCount + (existingOwn && !existingOwn.deletedAt ? 0 : 1),
                },
            };
        });
        await bumpNamespaceVersion(`lib:${userId}`);
        return result;
    }

    static async markCloudUploadComplete(
        userId: string,
        input: { assetId: string; rawKey: string; publicUrl: string; sizeBytes?: number; verifiedSizeBytes?: number; projectId?: string | null },
    ) {
        requireUserId(userId);
        const assetId = id(input.assetId, 'assetId');
        const db = getDb() as any;
        const result = await withAtomicUserTransaction(db, userId, async (txDb) => {
            const existing = await txDb.studioMediaAsset.findFirst({ where: { id: assetId, userId } });
            if (!existing) throw notFound('Library asset');
            if (input.projectId !== undefined) {
                const expectedProjectId = await this.requireProject(userId, input.projectId ? String(input.projectId) : null);
                assertSameProject('Library asset', existing.projectId, expectedProjectId);
            }
            const expectedPrefix = `library-raw/${userId}/${assetId}/`;
            if (!String(input.rawKey || '').startsWith(expectedPrefix) || String(input.rawKey).includes('..')) {
                throw new SocialDomainError('FORBIDDEN', 403, 'Invalid raw storage key.');
            }

            // Prefer authoritative R2 HeadObject byte count whenever provided
            const size = int(
                input.verifiedSizeBytes != null
                    ? input.verifiedSizeBytes
                    : (input.sizeBytes ?? Number(existing.rawSizeBytes || existing.fileSizeBytes || 0)),
            );
            if (size > MAX_SINGLE_LIBRARY_FILE_BYTES) {
                throw new SocialDomainError('FILE_TOO_LARGE', 413, 'Uploaded file exceeds the 300 MB limit.');
            }

            const existingCounted = existing && !existing.deletedAt && (existing.r2Key || existing.rawR2Key)
                ? Number(existing.fileSizeBytes || existing.rawSizeBytes || 0)
                : 0;
            const usageRows: any[] = await txDb.studioMediaAsset.findMany({
                where: { userId, deletedAt: null },
                select: { fileSizeBytes: true, rawSizeBytes: true, r2Key: true, rawR2Key: true },
            });
            let liveUsed = 0;
            for (const r of usageRows) {
                if (!r.r2Key && !r.rawR2Key) continue;
                const s = Number(r.fileSizeBytes || 0);
                liveUsed += s > 0 ? s : Number(r.rawSizeBytes || 0);
            }
            if (Math.max(0, liveUsed - existingCounted) + size > LIBRARY_QUOTA_BYTES) {
                throw new SocialDomainError(
                    'STORAGE_QUOTA_EXCEEDED',
                    413,
                    'Actual uploaded file size exceeds your 2 GB Library storage quota.',
                );
            }

            // Tiny non-media text/doc assets (< 64 KB) don't benefit from worker re-encoding — mark ready right away
            const skipCompress = existing.type === 'note' || (existing.type === 'document' && size < 65_536);

            const row = await txDb.studioMediaAsset.update({
                where: { id: assetId },
                data: {
                    rawR2Key: input.rawKey,
                    r2Key: skipCompress ? input.rawKey : null,
                    r2Url: skipCompress ? input.publicUrl : null,
                    rawSizeBytes: BigInt(size),
                    fileSizeBytes: BigInt(size),
                    compressionStatus: skipCompress ? 'ready' : 'media_queued',
                    compressionError: null,
                    deletedAt: null,
                },
            });
            return plain(row);
        });
        await bumpNamespaceVersion(`lib:${userId}`);
        return { asset: result, usage: await this.getStorageUsage(userId) };
    }

    static async abortCloudUpload(userId: string, assetIdInput: string) {
        requireUserId(userId);
        const assetId = id(assetIdInput, 'assetId');
        const db = getDb() as any;
        const existing = await db.studioMediaAsset.findFirst({ where: { id: assetId, userId } });
        if (!existing) {
            return {
                usage: await this.getStorageUsage(userId),
                r2KeysToDelete: [] as string[],
                r2PrefixesToDelete: [] as string[],
            };
        }
        const keys = [existing.rawR2Key, existing.r2Key, existing.hlsMasterKey, existing.thumbnailKey].filter(
            (k): k is string => typeof k === 'string' && k.length > 0
        );
        const prefixes = [`library-media/${userId}/${assetId}/`, `library-raw/${userId}/${assetId}/`];
        await db.studioMediaAsset.update({
            where: { id: assetId },
            data: {
                deletedAt: new Date(),
                rawR2Key: null,
                r2Key: null,
                r2Url: null,
                hlsMasterKey: null,
                hlsMasterUrl: null,
                thumbnailKey: null,
                thumbnailUrl: null,
                fileSizeBytes: BigInt(0),
                compressionStatus: 'failed',
            },
        });
        return {
            usage: await this.getStorageUsage(userId),
            r2KeysToDelete: Array.from(new Set(keys)),
            r2PrefixesToDelete: prefixes,
        };
    }

    static async ensureRequiredAssetsFolder(userId: string, projectId: string | null, dbOverride?: any) {
        requireUserId(userId);
        const scopedProjectId = dbOverride ? projectId : await this.requireProject(userId, projectId);
        const db = (dbOverride ?? getDb()) as any;
        const folderId = requiredAssetsFolderId(userId, scopedProjectId);
        if (typeof db.studioMediaFolder?.findFirst !== 'function') {
            return { id: folderId, userId, projectId: scopedProjectId, name: 'Required Assets', kind: 'required_assets', isProtected: true };
        }
        try {
            const existing = await db.studioMediaFolder.findFirst({ where: { id: folderId, userId } });
            if (existing) {
                if (existing.deletedAt || !existing.isProtected || existing.kind !== 'required_assets' || existing.name !== 'Required Assets') {
                    await db.studioMediaFolder.updateMany({
                        where: { id: folderId, userId },
                        data: { name: 'Required Assets', kind: 'required_assets', isProtected: true, deletedAt: null },
                    });
                }
                return { ...existing, name: 'Required Assets', kind: 'required_assets', isProtected: true, deletedAt: null };
            }
            return await db.studioMediaFolder.create({
                data: {
                    id: folderId,
                    userId,
                    projectId: scopedProjectId,
                    name: 'Required Assets',
                    kind: 'required_assets',
                    isProtected: true,
                    colorValue: BigInt(0xFF0066FF),
                    deletedAt: null,
                },
            });
        } catch {
            return { id: folderId, userId, projectId: scopedProjectId, name: 'Required Assets', kind: 'required_assets', isProtected: true };
        }
    }

    static async findProtectedAssetUsage(
        db: any,
        userId: string,
        candidateIds?: string[],
        projectId?: string | null,
    ): Promise<Map<string, string>> {
        const usage = new Map<string, string>();
        if (!db) return usage;

        const targetSet = candidateIds ? new Set(candidateIds) : null;
        const projectFilter = projectId ? { projectId } : {};
        const urlToId = new Map<string, string>();
        if (typeof db.studioMediaAsset?.findMany === 'function') {
            const assets: any[] =
                (await db.studioMediaAsset
                    .findMany({
                        where: { userId, deletedAt: null, ...projectFilter, ...(targetSet ? { id: { in: Array.from(targetSet) } } : {}) },
                        select: { id: true, r2Url: true, thumbnailUrl: true },
                    })
                    .catch(() => [])) || [];
            for (const a of assets) {
                if (typeof a.r2Url === 'string' && a.r2Url) urlToId.set(a.r2Url, String(a.id));
                if (typeof a.thumbnailUrl === 'string' && a.thumbnailUrl) urlToId.set(a.thumbnailUrl, String(a.id));
            }
        }

        const markRefs = (refs: unknown[], label: string) => {
            for (const id of extractLibraryIdsFromRefs(refs, userId, urlToId)) {
                if (!targetSet || targetSet.has(id)) {
                    if (!usage.has(id)) usage.set(id, label);
                }
            }
        };

        if (typeof db.carouselTemplate?.findMany === 'function') {
            const tpls: any[] =
                (await db.carouselTemplate
                    .findMany({
                        where: { userId, isSystem: false, ...projectFilter },
                        select: { name: true, referenceAssetIdsJson: true, referenceImageUrlsJson: true },
                    })
                    .catch(() => [])) || [];
            for (const t of tpls) {
                const label = `Carousel Template "${String(t.name || 'Custom')}"`;
                markRefs(Array.isArray(t.referenceAssetIdsJson) ? t.referenceAssetIdsJson : [], label);
                markRefs(Array.isArray(t.referenceImageUrlsJson) ? t.referenceImageUrlsJson : [], label);
            }
        }

        if (typeof db.videoAgentStyle?.findMany === 'function') {
            const styles: any[] =
                (await db.videoAgentStyle
                    .findMany({
                        where: { userId, ...projectFilter },
                        select: { name: true, referenceAssets: true },
                    })
                    .catch(() => [])) || [];
            for (const s of styles) {
                const label = `Editing Style "${String(s.name || 'Custom')}"`;
                markRefs(Array.isArray(s.referenceAssets) ? s.referenceAssets : [], label);
            }
        }

        if (typeof db.carouselRenderSession?.findMany === 'function') {
            const sessions: any[] =
                (await db.carouselRenderSession
                    .findMany({
                        where: {
                            userId,
                            ...projectFilter,
                            status: { in: ['queued', 'researching', 'sourcing_assets', 'building', 'rendering_slides', 'qa_checking', 'uploading'] },
                        },
                        select: { referenceAssetUrlsJson: true },
                    })
                    .catch(() => [])) || [];
            for (const sess of sessions) {
                markRefs(Array.isArray(sess.referenceAssetUrlsJson) ? sess.referenceAssetUrlsJson : [], 'Active Carousel Job');
            }
        }

        return usage;
    }

    static async linkAssetsToRequiredFolder(userId: string, projectId: string | null, refs: unknown[], dbOverride?: any): Promise<string[]> {
        requireUserId(userId);
        if (!Array.isArray(refs) || refs.length === 0) return [];
        const db = (dbOverride ?? getDb()) as any;
        const reqFolder = await this.ensureRequiredAssetsFolder(userId, projectId, db);
        const owned: any[] =
            (await db.studioMediaAsset
                ?.findMany?.({
                    where: { userId, deletedAt: null, ...(projectId ? { projectId } : {}) },
                    select: { id: true, r2Url: true, tags: true },
                })
                .catch(() => [])) || [];
        const urlToId = new Map<string, string>();
        for (const row of owned) {
            if (typeof row.r2Url === 'string' && row.r2Url) urlToId.set(row.r2Url, String(row.id));
        }
        const matchedIds = extractLibraryIdsFromRefs(refs, userId, urlToId).filter((aid) =>
            owned.some((o) => String(o.id) === aid)
        );
        if (matchedIds.length > 0 && typeof db.studioMediaAsset?.updateMany === 'function') {
            await db.studioMediaAsset.updateMany({
                where: { id: { in: matchedIds }, userId, deletedAt: null },
                data: { folderId: reqFolder.id },
            });
        }
        return matchedIds;
    }

    static async cleanupOrphanRequiredAssets(
        userId: string,
        projectId: string | null,
        candidateRefs: unknown[],
        dbOverride?: any,
    ): Promise<{ deletedIds: string[]; r2KeysToDelete: string[] }> {
        requireUserId(userId);
        if (!Array.isArray(candidateRefs) || candidateRefs.length === 0) {
            return { deletedIds: [], r2KeysToDelete: [] };
        }
        const db = (dbOverride ?? getDb()) as any;
        const reqFolderId = requiredAssetsFolderId(userId, projectId);
        const owned: any[] =
            (await db.studioMediaAsset
                ?.findMany?.({
                    where: { userId, deletedAt: null, ...(projectId ? { projectId } : {}) },
                    select: { id: true, folderId: true, r2Key: true, rawR2Key: true, r2Url: true },
                })
                .catch(() => [])) || [];
        const urlToId = new Map<string, string>();
        for (const row of owned) {
            if (typeof row.r2Url === 'string' && row.r2Url) urlToId.set(row.r2Url, String(row.id));
        }
        const candidateIds = extractLibraryIdsFromRefs(candidateRefs, userId, urlToId);
        if (candidateIds.length === 0) return { deletedIds: [], r2KeysToDelete: [] };

        const stillUsed = await this.findProtectedAssetUsage(db, userId, candidateIds);
        const toDeleteRows = owned.filter(
            (r) => candidateIds.includes(String(r.id)) && !stillUsed.has(String(r.id)) && String(r.folderId || '') === reqFolderId,
        );
        if (toDeleteRows.length === 0) return { deletedIds: [], r2KeysToDelete: [] };

        const r2KeysToDelete: string[] = [];
        const deletedIds: string[] = [];
        for (const row of toDeleteRows) {
            deletedIds.push(String(row.id));
            if (row.r2Key) r2KeysToDelete.push(String(row.r2Key));
            if (row.rawR2Key) r2KeysToDelete.push(String(row.rawR2Key));
        }
        await db.studioMediaAsset.updateMany({
            where: { id: { in: deletedIds }, userId },
            data: { deletedAt: new Date(), rawR2Key: null, r2Key: null, r2Url: null, fileSizeBytes: BigInt(0) },
        });
        return { deletedIds, r2KeysToDelete: Array.from(new Set(r2KeysToDelete)) };
    }

    static async softDeleteAsset(userId: string, assetIdInput: string, projectId?: string | null) {
        requireUserId(userId);
        const assetId = id(assetIdInput, 'assetId');
        const db = getDb() as any;
        const existing = await db.studioMediaAsset.findFirst({ where: { id: assetId, userId } });
        if (!existing) throw notFound('Library asset');
        if (projectId !== undefined) {
            const scopedProjectId = await this.requireProject(userId, projectId ? String(projectId) : null);
            assertSameProject('Library asset', existing.projectId, scopedProjectId);
        }
        const usage = await this.findProtectedAssetUsage(db, userId, [assetId], existing.projectId ?? null);
        const refReason = usage.get(assetId);
        if (refReason) {
            throw new SocialDomainError(
                'ASSET_IN_USE',
                409,
                `Protected file: currently attached to ${refReason}. Delete that template/style first to remove this asset.`
            );
        }

        const keys = [existing.rawR2Key, existing.r2Key, existing.hlsMasterKey, existing.thumbnailKey].filter(
            (k): k is string => typeof k === 'string' && k.length > 0
        );
        const prefixes = [`library-media/${userId}/${assetId}/`, `library-raw/${userId}/${assetId}/`];
        await db.studioMediaAsset.update({
            where: { id: assetId },
            data: {
                deletedAt: new Date(),
                rawR2Key: null,
                r2Key: null,
                r2Url: null,
                hlsMasterKey: null,
                hlsMasterUrl: null,
                thumbnailKey: null,
                thumbnailUrl: null,
                fileSizeBytes: BigInt(0),
            },
        });
        return {
            deletedId: assetId,
            r2KeysToDelete: Array.from(new Set(keys)),
            r2PrefixesToDelete: prefixes,
            usage: await this.getStorageUsage(userId),
        };
    }

    /**
     * Strict workspace readiness gate: extracts any Library asset IDs or R2 keys/URLs and verifies
     * all referenced cloud media files have finished processing (`compressionStatus === 'ready'`).
     * Throws 409 MEDIA_STILL_PROCESSING if any item is still uploading, queued, processing, or failed.
     */
    static async assertLibraryAssetsReady(
        userId: string,
        inputs: Array<string | null | undefined>,
        projectId?: string | null,
    ): Promise<void> {
        requireUserId(userId);
        const refs = inputs.map((v) => String(v || '').trim()).filter(Boolean);
        if (!refs.length) return;

        const referencedAssetIds = new Set<string>();
        const unkeyedRawRefs: string[] = [];

        for (const ref of refs) {
            if (ID_RE.test(ref) && ref.startsWith('lib_')) {
                referencedAssetIds.add(ref);
                continue;
            }
            const m = ref.match(/library-(?:raw|media)\/([^/]+)\/([^/]+)\//);
            if (m) {
                if (m[1] !== userId) {
                    throw new SocialDomainError('FORBIDDEN', 403, 'Referenced Library asset belongs to another account.');
                }
                referencedAssetIds.add(m[2]);
            } else if (ref.includes('library-raw/')) {
                unkeyedRawRefs.push(ref);
            }
        }

        if (unkeyedRawRefs.length > 0) {
            throw new SocialDomainError(
                'MEDIA_STILL_PROCESSING',
                409,
                'Uploaded media is still processing. Please wait until processing finishes.'
            );
        }
        if (referencedAssetIds.size === 0) return;

        const db = getDb() as any;
        if (typeof db.studioMediaAsset?.findMany !== 'function') return;
        const rows: any[] = await db.studioMediaAsset.findMany({
            where: { id: { in: Array.from(referencedAssetIds) }, deletedAt: null },
            select: { id: true, userId: true, projectId: true, name: true, type: true, compressionStatus: true, compressionError: true },
        });
        for (const row of rows) {
            if (row.userId !== userId) {
                throw new SocialDomainError('FORBIDDEN', 403, 'Referenced Library asset belongs to another account.');
            }
            if (projectId && row.projectId && String(row.projectId) !== String(projectId)) {
                throw new SocialDomainError('CROSS_PROJECT_CONFLICT', 409, `"${row.name || row.id}" belongs to another project.`);
            }
            if (row.type === 'note') continue;
            if (row.compressionStatus !== 'ready') {
                const detail =
                    row.compressionStatus === 'failed' && row.compressionError
                        ? `: ${row.compressionError}`
                        : ' is still processing. Wait until it finishes before using it.';
                throw new SocialDomainError(
                    'MEDIA_STILL_PROCESSING',
                    409,
                    `"${row.name || row.id}"${detail}`
                );
            }
        }
    }

    static async pull(userId: string, opts: { projectId?: string | null; since?: string | null } = {}) {
        requireUserId(userId);
        const projectId = await this.requireProject(userId, opts.projectId ?? null);
        const since = opts.since ? new Date(opts.since) : null;
        if (since && Number.isNaN(since.getTime())) throw invalid('since must be an ISO date');

        const loadPull = async () => {
            if (projectId && !opts.since) {
                await this.ensureRequiredAssetsFolder(userId, projectId);
            }
            // STRICT ISOLATION: never omit projectId from `where`; null matches only projectless rows, never another project's folders/items.
            const where: any = { userId, projectId: projectId ?? null, ...(since ? { updatedAt: { gt: since } } : {}) };
            const db = getDb() as any;
            const [rawFolders, items, usage] = await Promise.all([
                db.studioMediaFolder.findMany({ where, orderBy: { updatedAt: 'asc' }, take: 5000 }),
                db.studioMediaAsset.findMany({ where, orderBy: { updatedAt: 'asc' }, take: 5000 }),
                this.getStorageUsage(userId),
            ]);

            const expectedReqId = projectId ? requiredAssetsFolderId(userId, projectId) : null;
            const folders = (rawFolders as any[]).filter((f) => {
                if (!expectedReqId) return true;
                const fid = String(f?.id || '');
                const isReq = f?.kind === 'required_assets' || fid.startsWith('req_') || String(f?.name || '').trim().toLowerCase() === 'required assets';
                return !isReq || fid === expectedReqId;
            });

            const protectedMap = await this.findProtectedAssetUsage(
                db,
                userId,
                items.filter((i: any) => !i.deletedAt).map((i: any) => String(i.id)),
                projectId,
            );

            // Compute coverImageUrl fallback from first image inside each folder when folder.coverImageUrl is unset
            const folderCoverFallback = new Map<string, string>();
            for (const item of items) {
                if (item.deletedAt || !item.folderId || item.type !== 'image') continue;
                if (!folderCoverFallback.has(String(item.folderId))) {
                    const candidate = (item.r2Url && String(item.r2Url)) || '';
                    if (candidate) folderCoverFallback.set(String(item.folderId), candidate);
                }
            }

            return {
                folders: folders.map((f: any) => ({
                    ...plain(f),
                    coverImageUrl: f.coverImageUrl || folderCoverFallback.get(String(f.id)) || null,
                })),
                items: items.map((i: any) => ({
                    ...plain(i),
                    isProtected: protectedMap.has(String(i.id)),
                    protectedReason: protectedMap.get(String(i.id)) || null,
                })),
                storage: usage,
                serverTime: new Date().toISOString(),
            };
        };

        if (since) {
            return loadPull();
        }
        const ver = await getNamespaceVersion(`lib:${userId}`);
        return getOrSetCacheJson(
            `lib:pull:v${ver}:${userId}:${projectId || '_root'}`,
            20,
            loadPull,
            { l1CapSec: 4 },
        );
    }

    static async push(userId: string, input: LibrarySyncInput) {
        requireUserId(userId);
        const projectId = await this.requireProject(userId, input?.projectId ? String(input.projectId) : null);
        const deviceId = input?.deviceId == null ? null : str(input.deviceId, 128);
        const folders = Array.isArray(input?.folders) ? input.folders : [];
        const items = Array.isArray(input?.items) ? input.items : [];
        const delF = Array.isArray(input?.deletedFolderIds) ? input.deletedFolderIds.map((x) => id(x, 'deletedFolderIds[]')) : [];
        const delI = Array.isArray(input?.deletedItemIds) ? input.deletedItemIds.map((x) => id(x, 'deletedItemIds[]')) : [];
        if (folders.length + items.length + delF.length + delI.length > MAX_BATCH) throw invalid(`At most ${MAX_BATCH} changes per sync`);

        const folderRows = folders.map((f) => ({
            id: id(f?.id, 'folders[].id'),
            name: (str(f?.name, 64) ?? 'Untitled').slice(0, 64),
            colorValue: BigInt(int(f?.colorValue, 0, 0xffffffff)),
            parentId: optId(f?.parentId, 'folders[].parentId'),
            ...(typeof f?.coverImageUrl === 'string' && f.coverImageUrl.trim() ? { coverImageUrl: f.coverImageUrl.trim().slice(0, 1200) } : {}),
        }));
        const itemRows = items.map((i) => {
            const type = String(i?.type || 'other');
            if (!ITEM_TYPES.includes(type)) throw invalid(`items[].type must be one of ${ITEM_TYPES.join(', ')}`);
            return {
                id: id(i?.id, 'items[].id'),
                folderId: optId(i?.folderId, 'items[].folderId'),
                pieceId: optId(i?.pieceId, 'items[].pieceId'),
                name: str(i?.name, 200) ?? 'Untitled item',
                type,
                durationMs: int(i?.durationMs, 0, 24 * 3600_000),
                fileSizeBytes: BigInt(int(i?.fileSizeBytes)),
                takeIndex: i?.takeIndex == null ? null : int(i.takeIndex, 1, 10_000),
                tags: Array.isArray(i?.tags) ? i.tags.filter((t: unknown) => typeof t === 'string').slice(0, 30).map((t: string) => t.slice(0, 60)) : [],
                noteContent: str(i?.noteContent, 20_000),
                noteCategory: str(i?.noteCategory, 40),
                localPath: str(i?.localPath, 1000),
            };
        });

        const db = getDb() as any;
        const expectedReqId = projectId ? requiredAssetsFolderId(userId, projectId) : null;
        for (const f of folderRows) {
            const isSystemReqShape =
                f.id.startsWith('req_') || f.name.trim().toLowerCase() === 'required assets';
            if (isSystemReqShape && f.id !== expectedReqId) {
                throw new SocialDomainError(
                    'CROSS_PROJECT_CONFLICT',
                    409,
                    'Required Assets folder belongs to another project or cannot be duplicated.'
                );
            }
        }

        const allIds = [...folderRows.map((f) => f.id), ...delF];
        const allItemIds = [...itemRows.map((i) => i.id), ...delI];
        const [foreignF, foreignI] = await Promise.all([
            allIds.length ? db.studioMediaFolder.findMany({ where: { id: { in: allIds }, NOT: { userId } }, select: { id: true } }) : [],
            allItemIds.length ? db.studioMediaAsset.findMany({ where: { id: { in: allItemIds }, NOT: { userId } }, select: { id: true } }) : [],
        ]);
        if (foreignF.length || foreignI.length) throw new SocialDomainError('ID_CONFLICT', 409, 'Some library ids belong to another account.');

        // Guard 1: Protect Required Assets folder, cross-project ownership & actively referenced assets.
        if (delF.length > 0 && typeof db.studioMediaFolder?.findMany === 'function') {
            const targetFolders: any[] =
                (await db.studioMediaFolder
                    .findMany({ where: { id: { in: delF }, userId }, select: { id: true, projectId: true, name: true, kind: true, isProtected: true } })
                    .catch(() => [])) || [];
            for (const tf of targetFolders) {
                assertSameProject('Folder', tf.projectId, projectId);
            }
            const lockedFolder = targetFolders.find((f) => f.isProtected || f.kind === 'required_assets');
            if (lockedFolder) {
                throw new SocialDomainError(
                    'PROTECTED_FOLDER',
                    409,
                    'Required Assets is a system-protected folder holding template & style references and cannot be deleted.'
                );
            }
            const folderAssetRows: any[] =
                (await db.studioMediaAsset
                    .findMany({ where: { userId, projectId: projectId ?? null, folderId: { in: delF }, deletedAt: null }, select: { id: true } })
                    .catch(() => [])) || [];
            const folderAssetIds = folderAssetRows.map((r) => String(r.id));
            if (folderAssetIds.length > 0) {
                const usage = await this.findProtectedAssetUsage(db, userId, folderAssetIds, projectId);
                if (usage.size > 0) {
                    const firstReason = Array.from(usage.values())[0];
                    throw new SocialDomainError(
                        'ASSET_IN_USE',
                        409,
                        `Cannot delete folder containing protected files referenced by ${firstReason}.`
                    );
                }
            }
        }

        if (delI.length > 0) {
            const targetItems: any[] =
                (await db.studioMediaAsset
                    .findMany({ where: { id: { in: delI }, userId }, select: { id: true, projectId: true } })
                    .catch(() => [])) || [];
            for (const ti of targetItems) {
                assertSameProject('Library asset', ti.projectId, projectId);
            }
            const usage = await this.findProtectedAssetUsage(db, userId, delI, projectId);
            if (usage.size > 0) {
                const firstReason = Array.from(usage.values())[0];
                throw new SocialDomainError(
                    'ASSET_IN_USE',
                    409,
                    `Protected file is referenced by ${firstReason}. Delete that template/style first to remove this file.`
                );
            }
        }

        if (itemRows.length > 0) {
            const usage = await this.findProtectedAssetUsage(db, userId, itemRows.map((i) => i.id));
            for (const item of itemRows) {
                const refReason = usage.get(item.id);
                if (!refReason) continue;
                const existing = await db.studioMediaAsset?.findFirst?.({
                    where: { id: item.id, userId },
                    select: { folderId: true, projectId: true },
                });
                const reqFolderId = requiredAssetsFolderId(userId, existing?.projectId || projectId);
                if (existing?.folderId === reqFolderId && item.folderId !== reqFolderId) {
                    throw new SocialDomainError(
                        'ASSET_IN_USE',
                        409,
                        `Protected file stays in Required Assets while referenced by ${refReason}.`
                    );
                }
            }
        }

        const now = new Date();
        for (const f of folderRows) {
            const existing = await db.studioMediaFolder.findFirst({
                where: { id: f.id, userId },
                select: { id: true, projectId: true, isProtected: true, kind: true },
            });
            if (existing) {
                assertSameProject('Folder', existing.projectId, projectId);
            }
            if (existing?.isProtected || existing?.kind === 'required_assets') {
                continue; // Do not overwrite system Required Assets metadata from client sync
            }
            if (existing) await db.studioMediaFolder.updateMany({ where: { id: f.id, userId, projectId: projectId ?? null }, data: { ...f, deletedAt: null } });
            else await db.studioMediaFolder.create({ data: { ...f, userId, projectId } });
        }
        for (const i of itemRows) {
            const existing = await db.studioMediaAsset.findFirst({
                where: { id: i.id, userId },
                select: { id: true, projectId: true, r2Key: true, rawR2Key: true, r2Url: true, fileSizeBytes: true, durationMs: true, compressionStatus: true },
            });
            if (existing) {
                assertSameProject('Library asset', existing.projectId, projectId);
            }
            if (i.folderId && typeof db.studioMediaFolder?.findFirst === 'function') {
                const targetFolder = await db.studioMediaFolder.findFirst({
                    where: { id: i.folderId, userId, deletedAt: null },
                    select: { id: true, projectId: true },
                });
                if (targetFolder) {
                    assertSameProject('Target folder', targetFolder.projectId, projectId);
                }
            }
            const hasCloudFile = Boolean(existing?.r2Key || existing?.rawR2Key);
            const data = {
                ...i,
                // Preserve server-tracked compressed byte size & duration once cloud-backed
                ...(hasCloudFile ? { fileSizeBytes: existing.fileSizeBytes } : {}),
                ...(hasCloudFile && Number(existing?.durationMs || 0) > 0 && !i.durationMs ? { durationMs: existing.durationMs } : {}),
                ...(deviceId ? { deviceId } : {}),
                deletedAt: null,
            };
            if (existing) await db.studioMediaAsset.updateMany({ where: { id: i.id, userId, projectId: projectId ?? null }, data });
            else await db.studioMediaAsset.create({ data: { ...data, userId, projectId } });
        }
        if (delF.length) await db.studioMediaFolder.updateMany({ where: { id: { in: delF }, userId, projectId: projectId ?? null }, data: { deletedAt: now } });

        const r2KeysToDelete: string[] = [];
        const r2PrefixesToDelete: string[] = [];
        const deletedAssetIds = new Set<string>(delI);
        if (delF.length) {
            const folderItems: any[] = await db.studioMediaAsset.findMany({
                where: { userId, projectId: projectId ?? null, folderId: { in: delF }, deletedAt: null },
                select: { id: true, r2Key: true, rawR2Key: true, hlsMasterKey: true, thumbnailKey: true },
            });
            for (const row of folderItems) {
                deletedAssetIds.add(row.id);
                r2PrefixesToDelete.push(`library-media/${userId}/${row.id}/`, `library-raw/${userId}/${row.id}/`);
                if (row.r2Key) r2KeysToDelete.push(row.r2Key);
                if (row.rawR2Key) r2KeysToDelete.push(row.rawR2Key);
                if (row.hlsMasterKey) r2KeysToDelete.push(row.hlsMasterKey);
                if (row.thumbnailKey) r2KeysToDelete.push(row.thumbnailKey);
            }
        }
        if (delI.length) {
            const directItems: any[] = await db.studioMediaAsset.findMany({
                where: { userId, projectId: projectId ?? null, id: { in: delI } },
                select: { id: true, r2Key: true, rawR2Key: true, hlsMasterKey: true, thumbnailKey: true },
            });
            for (const row of directItems) {
                r2PrefixesToDelete.push(`library-media/${userId}/${row.id}/`, `library-raw/${userId}/${row.id}/`);
                if (row.r2Key) r2KeysToDelete.push(row.r2Key);
                if (row.rawR2Key) r2KeysToDelete.push(row.rawR2Key);
                if (row.hlsMasterKey) r2KeysToDelete.push(row.hlsMasterKey);
                if (row.thumbnailKey) r2KeysToDelete.push(row.thumbnailKey);
            }
        }
        if (deletedAssetIds.size > 0) {
            await db.studioMediaAsset.updateMany({
                where: { id: { in: Array.from(deletedAssetIds) }, userId },
                data: {
                    deletedAt: now,
                    r2Key: null,
                    rawR2Key: null,
                    r2Url: null,
                    hlsMasterKey: null,
                    hlsMasterUrl: null,
                    thumbnailKey: null,
                    thumbnailUrl: null,
                    fileSizeBytes: BigInt(0),
                },
            });
        }

        await bumpNamespaceVersion(`lib:${userId}`);

        return {
            folders: folderRows.length,
            items: itemRows.length,
            deleted: delF.length + deletedAssetIds.size,
            r2KeysToDelete: Array.from(new Set(r2KeysToDelete)),
            r2PrefixesToDelete: Array.from(new Set(r2PrefixesToDelete)),
            storage: await this.getStorageUsage(userId),
        };
    }
}
