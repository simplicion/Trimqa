/**
 * Shared Cloudflare R2 storage helper for apps/backend.
 * Uses @aws-sdk/client-s3 and @aws-sdk/lib-storage (no external @workspace/integrations dependency).
 * Missing credentials fail loudly with StorageNotConfiguredError (503 STORAGE_UNAVAILABLE).
 */
import crypto from 'crypto';
import fs from 'fs';
import path from 'path';
import { spawn } from 'child_process';
import {
    AbortMultipartUploadCommand,
    CompleteMultipartUploadCommand,
    CopyObjectCommand,
    CreateMultipartUploadCommand,
    DeleteObjectCommand,
    DeleteObjectsCommand,
    GetObjectCommand,
    HeadObjectCommand,
    ListObjectsV2Command,
    PutObjectCommand,
    S3Client,
} from '@aws-sdk/client-s3';
import { Upload } from '@aws-sdk/lib-storage';

export class StorageNotConfiguredError extends Error {
    constructor(message = 'R2 storage is not configured (R2_ENDPOINT, R2_ACCESS_KEY, R2_SECRET_KEY, R2_BUCKET_NAME).') {
        super(message);
        this.name = 'StorageNotConfigured';
    }
}

interface R2Config {
    endpoint: string;
    accessKeyId: string;
    secretAccessKey: string;
    bucket: string;
}

function readR2Config(): R2Config | null {
    const env = process.env;
    const endpoint = (env.CLOUDFLARE_R2_ENDPOINT || env.R2_ENDPOINT || '').trim();
    const accessKeyId = (env.CLOUDFLARE_R2_ACCESS_KEY_ID || env.R2_ACCESS_KEY || '').trim();
    const secretAccessKey = (env.CLOUDFLARE_R2_SECRET_ACCESS_KEY || env.R2_SECRET_KEY || '').trim();
    const bucket = (env.CLOUDFLARE_R2_BUCKET_NAME || env.R2_BUCKET_NAME || '').trim();
    if (!endpoint || !accessKeyId || !secretAccessKey || !bucket) return null;
    return { endpoint, accessKeyId, secretAccessKey, bucket };
}

export function isR2Configured(): boolean {
    return readR2Config() !== null;
}

export function assertR2Configured(): void {
    if (!readR2Config()) throw new StorageNotConfiguredError();
}

let cachedClient: S3Client | null = null;
let cachedSignature = '';

function getR2Client(): { client: S3Client; bucket: string; endpoint: string } {
    const cfg = readR2Config();
    if (!cfg) throw new StorageNotConfiguredError();
    const sig = `${cfg.endpoint}|${cfg.accessKeyId}|${cfg.bucket}`;
    if (!cachedClient || cachedSignature !== sig) {
        cachedClient = new S3Client({
            region: 'auto',
            endpoint: cfg.endpoint,
            credentials: { accessKeyId: cfg.accessKeyId, secretAccessKey: cfg.secretAccessKey },
            maxAttempts: 3,
        });
        cachedSignature = sig;
    }
    return { client: cachedClient, bucket: cfg.bucket, endpoint: cfg.endpoint };
}

function cleanKey(key: string): string {
    return String(key || '').replace(/^\/+/, '');
}

function publicBaseUrl(): string | null {
    const env = process.env;
    const raw = (env.CLOUDFLARE_R2_PUBLIC_URL || env.R2_PUBLIC_URL || env.REELS_CDN_URL || '').trim();
    return raw ? raw.replace(/\/+$/, '') : null;
}

export function getR2PublicUrl(key: string): string {
    const normalized = cleanKey(key);
    const base = publicBaseUrl();
    if (base) return `${base}/${normalized}`;
    const cfg = readR2Config();
    if (!cfg) throw new StorageNotConfiguredError();
    return `${cfg.endpoint.replace(/\/+$/, '')}/${cfg.bucket}/${normalized}`;
}

export async function uploadBufferToR2(body: Buffer, key: string, contentType: string): Promise<{ key: string; url: string }> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    await client.send(
        new PutObjectCommand({
            Bucket: bucket,
            Key: normalized,
            Body: body,
            ContentType: contentType,
        }),
    );
    return { key: normalized, url: getR2PublicUrl(normalized) };
}

export async function streamFileToR2(filePath: string, key: string, contentType: string): Promise<string> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    await new Upload({
        client,
        params: {
            Bucket: bucket,
            Key: normalized,
            Body: fs.createReadStream(filePath),
            ContentType: contentType,
        },
        queueSize: 4,
        partSize: 8 * 1024 * 1024,
    }).done();
    return getR2PublicUrl(normalized);
}

function awsUriEncode(value: string): string {
    return encodeURIComponent(value).replace(
        /[!'()*]/g,
        (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`
    );
}

function encodeS3UriPath(value: string): string {
    return value
        .split('/')
        .map((seg) => awsUriEncode(seg))
        .join('/');
}

function hmacSha256(key: Buffer | string, data: string): Buffer {
    return crypto.createHmac('sha256', key).update(data, 'utf8').digest();
}

function presignR2Request(params: {
    method: 'GET' | 'PUT' | 'POST';
    key: string;
    expiresInSec?: number;
    extraQuery?: Array<[string, string]>;
}): { uploadUrl: string; publicUrl: string; key: string } {
    const cfg = readR2Config();
    if (!cfg) throw new StorageNotConfiguredError();

    const normalized = cleanKey(params.key);
    const endpointUrl = new URL(cfg.endpoint.replace(/\/+$/, ''));
    const host = endpointUrl.host;
    const basePath = endpointUrl.pathname.replace(/\/+$/, '');
    const canonicalUri = `${basePath}/${encodeS3UriPath(cfg.bucket)}/${encodeS3UriPath(normalized)}`;

    const now = new Date();
    const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, ''); // YYYYMMDDTHHMMSSZ
    const dateStamp = amzDate.slice(0, 8);
    const region = 'auto';
    const service = 's3';
    const credentialScope = `${dateStamp}/${region}/${service}/aws4_request`;
    const clampedExpires = Math.max(60, Math.min(3600, Math.round(params.expiresInSec ?? 900)));

    const queryPairs: Array<[string, string]> = [
        ['X-Amz-Algorithm', 'AWS4-HMAC-SHA256'],
        ['X-Amz-Credential', `${cfg.accessKeyId}/${credentialScope}`],
        ['X-Amz-Date', amzDate],
        ['X-Amz-Expires', String(clampedExpires)],
        ['X-Amz-SignedHeaders', 'host'],
        ...(params.extraQuery || []),
    ];
    // AWS SigV4 requires strict UTF-8 / code-point byte sorting AFTER RFC 3986 encoding
    // (NOT String.localeCompare, which wrongly puts 'partNumber'/'uploadId' before 'X-Amz-*').
    const encodedPairs: Array<[string, string]> = queryPairs.map(([k, v]) => [awsUriEncode(k), awsUriEncode(v)]);
    encodedPairs.sort((a, b) =>
        a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0
    );
    const canonicalQuery = encodedPairs.map(([k, v]) => `${k}=${v}`).join('&');

    const canonicalHeaders = `host:${host}\n`;
    const canonicalRequest = [
        params.method,
        canonicalUri,
        canonicalQuery,
        canonicalHeaders,
        'host',
        'UNSIGNED-PAYLOAD',
    ].join('\n');

    const stringToSign = [
        'AWS4-HMAC-SHA256',
        amzDate,
        credentialScope,
        crypto.createHash('sha256').update(canonicalRequest, 'utf8').digest('hex'),
    ].join('\n');

    const kDate = hmacSha256(`AWS4${cfg.secretAccessKey}`, dateStamp);
    const kRegion = hmacSha256(kDate, region);
    const kService = hmacSha256(kRegion, service);
    const kSigning = hmacSha256(kService, 'aws4_request');
    const signature = crypto.createHmac('sha256', kSigning).update(stringToSign, 'utf8').digest('hex');

    const uploadUrl = `${endpointUrl.origin}${canonicalUri}?${canonicalQuery}&X-Amz-Signature=${signature}`;
    return { uploadUrl, publicUrl: getR2PublicUrl(normalized), key: normalized };
}

export async function headR2Object(key: string): Promise<{ sizeBytes: number; contentType: string | null } | null> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    try {
        const resp = await client.send(new HeadObjectCommand({ Bucket: bucket, Key: normalized }));
        return {
            sizeBytes: Number(resp.ContentLength ?? 0),
            contentType: resp.ContentType ?? null,
        };
    } catch (err: any) {
        const code = err?.$metadata?.httpStatusCode;
        if (code === 404 || err?.name === 'NotFound') return null;
        throw err;
    }
}

/**
 * Generates an AWS Signature V4 presigned PUT URL directly targeting Cloudflare R2.
 * Allows up to 300 MB video uploads directly to R2 without hitting Cloudflare CDN's 100 MB API proxy cap.
 */
export function createR2PresignedPutUrl(key: string, expiresInSec = 900): { uploadUrl: string; publicUrl: string; key: string } {
    return presignR2Request({ method: 'PUT', key, expiresInSec });
}

export function createR2PresignedGetUrl(key: string, expiresInSec = 3600): string {
    return presignR2Request({ method: 'GET', key, expiresInSec }).uploadUrl;
}

/**
 * Generates an AWS Signature V4 presigned PUT URL for a single S3/R2 multipart upload chunk.
 */
export function createR2PresignedPartUrl(
    key: string,
    uploadId: string,
    partNumber: number,
    expiresInSec = 1800
): { uploadUrl: string; partNumber: number } {
    const out = presignR2Request({
        method: 'PUT',
        key,
        expiresInSec,
        extraQuery: [
            ['partNumber', String(partNumber)],
            ['uploadId', uploadId],
        ],
    });
    return { uploadUrl: out.uploadUrl, partNumber };
}

export async function initR2MultipartUpload(
    key: string,
    contentType: string
): Promise<{ key: string; uploadId: string; publicUrl: string }> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    const out = await client.send(
        new CreateMultipartUploadCommand({
            Bucket: bucket,
            Key: normalized,
            ContentType: contentType || 'application/octet-stream',
        })
    );
    if (!out.UploadId) {
        throw new Error('R2 did not return an UploadId for multipart upload.');
    }
    return {
        key: normalized,
        uploadId: out.UploadId,
        publicUrl: getR2PublicUrl(normalized),
    };
}

export async function completeR2MultipartUpload(
    key: string,
    uploadId: string,
    parts: Array<{ partNumber: number; etag: string }>
): Promise<{ key: string; publicUrl: string }> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    const sorted = [...parts]
        .filter((p) => Number.isFinite(p.partNumber) && p.partNumber >= 1 && String(p.etag || '').trim().length > 0)
        .sort((a, b) => a.partNumber - b.partNumber)
        .map((p) => ({
            PartNumber: Math.trunc(p.partNumber),
            ETag: String(p.etag).trim(),
        }));
    await client.send(
        new CompleteMultipartUploadCommand({
            Bucket: bucket,
            Key: normalized,
            UploadId: uploadId,
            MultipartUpload: { Parts: sorted },
        })
    );
    return { key: normalized, publicUrl: getR2PublicUrl(normalized) };
}

export async function abortR2MultipartUpload(key: string, uploadId: string): Promise<void> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    await client.send(
        new AbortMultipartUploadCommand({
            Bucket: bucket,
            Key: normalized,
            UploadId: uploadId,
        })
    );
}

export function extractR2KeyFromUrl(urlOrKey: string): string | null {
    const raw = String(urlOrKey || '').trim();
    if (!raw) return null;
    if (!/^https?:\/\//i.test(raw)) return cleanKey(raw) || null;
    const base = publicBaseUrl();
    if (base && raw.startsWith(`${base}/`)) {
        return cleanKey(raw.slice(base.length + 1)) || null;
    }
    const cfg = readR2Config();
    if (cfg) {
        const endpointPrefix = `${cfg.endpoint.replace(/\/+$/, '')}/${cfg.bucket}/`;
        if (raw.startsWith(endpointPrefix)) {
            return cleanKey(raw.slice(endpointPrefix.length)) || null;
        }
    }
    try {
        return cleanKey(new URL(raw).pathname) || null;
    } catch {
        return null;
    }
}

export async function copyObjectInR2(sourceUrlOrKey: string, destKey: string): Promise<string> {
    const { client, bucket } = getR2Client();
    const srcKey = extractR2KeyFromUrl(sourceUrlOrKey);
    const cleanDest = cleanKey(destKey);
    if (!srcKey || !cleanDest) {
        throw new Error('Invalid R2 copy source or destination key.');
    }
    if (srcKey === cleanDest) return getR2PublicUrl(cleanDest);
    const copySource = `${bucket}/${srcKey.split('/').map(encodeURIComponent).join('/')}`;
    await client.send(
        new CopyObjectCommand({
            Bucket: bucket,
            CopySource: copySource,
            Key: cleanDest,
        }),
    );
    return getR2PublicUrl(cleanDest);
}

export async function deleteObjectFromR2(urlOrKey: string): Promise<void> {
    const { client, bucket, endpoint } = getR2Client();
    let key = String(urlOrKey || '').trim();
    if (!key) return;
    const base = publicBaseUrl();
    if (base && key.startsWith(`${base}/`)) {
        key = key.slice(base.length + 1);
    } else if (/^https?:\/\//i.test(key)) {
        const endpointPrefix = `${endpoint.replace(/\/+$/, '')}/${bucket}/`;
        if (key.startsWith(endpointPrefix)) key = key.slice(endpointPrefix.length);
        else {
            try {
                key = new URL(key).pathname;
            } catch {
                return;
            }
        }
    }
    const normalized = cleanKey(key);
    if (!normalized) return;
    await client.send(new DeleteObjectCommand({ Bucket: bucket, Key: normalized }));
}

export async function getR2ObjectStream(key: string, rangeHeader?: string) {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(key);
    return client.send(
        new GetObjectCommand({
            Bucket: bucket,
            Key: normalized,
            ...(rangeHeader ? { Range: rangeHeader } : {}),
        })
    );
}

export function mimeTypeForMediaFilename(filePathOrName: string): string {
    const lower = path.basename(filePathOrName).toLowerCase();
    if (lower.endsWith('.m3u8')) return 'application/vnd.apple.mpegurl';
    if (lower.endsWith('.m4s')) return 'video/iso.segment';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.ts')) return 'video/mp2t';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    return 'application/octet-stream';
}

export async function listR2KeysByPrefix(
    prefix: string,
    opts?: { olderThanMs?: number }
): Promise<Array<{ key: string; size: number; lastModified?: Date }>> {
    const { client, bucket } = getR2Client();
    const normalized = cleanKey(prefix);
    if (!normalized) return [];
    const results: Array<{ key: string; size: number; lastModified?: Date }> = [];
    let continuationToken: string | undefined;
    const cutoff = opts?.olderThanMs ? Date.now() - opts.olderThanMs : null;

    do {
        const res = await client.send(
            new ListObjectsV2Command({
                Bucket: bucket,
                Prefix: normalized,
                ...(continuationToken ? { ContinuationToken: continuationToken } : {}),
            })
        );
        for (const obj of res.Contents || []) {
            if (!obj.Key) continue;
            if (cutoff !== null && obj.LastModified && obj.LastModified.getTime() > cutoff) continue;
            results.push({
                key: obj.Key,
                size: Number(obj.Size || 0),
                lastModified: obj.LastModified,
            });
        }
        continuationToken = res.IsTruncated ? res.NextContinuationToken : undefined;
    } while (continuationToken);

    return results;
}

export async function deletePrefixFromR2(prefix: string): Promise<number> {
    const { client, bucket } = getR2Client();
    const objects = await listR2KeysByPrefix(prefix);
    if (!objects.length) return 0;

    let deleted = 0;
    for (let i = 0; i < objects.length; i += 1000) {
        const batch = objects.slice(i, i + 1000).map((o) => ({ Key: o.key }));
        await client.send(
            new DeleteObjectsCommand({
                Bucket: bucket,
                Delete: { Objects: batch, Quiet: true },
            })
        );
        deleted += batch.length;
    }
    return deleted;
}

export async function downloadR2ObjectToFile(key: string, destPath: string): Promise<void> {
    const res = await getR2ObjectStream(key);
    if (!res.Body) throw new Error(`Empty R2 body for key ${key}`);
    await fs.promises.mkdir(path.dirname(destPath), { recursive: true });
    const out = fs.createWriteStream(destPath);
    await new Promise<void>((resolve, reject) => {
        (res.Body as NodeJS.ReadableStream).pipe(out).on('finish', resolve).on('error', reject);
    });
}

async function walkFilesRecursively(dir: string): Promise<string[]> {
    const entries = await fs.promises.readdir(dir, { withFileTypes: true });
    const files: string[] = [];
    for (const ent of entries) {
        const full = path.join(dir, ent.name);
        if (ent.isDirectory()) files.push(...(await walkFilesRecursively(full)));
        else if (ent.isFile()) files.push(full);
    }
    return files;
}

export async function uploadDirectoryToR2Prefix(
    localDir: string,
    r2Prefix: string,
    concurrency = 8
): Promise<{ uploadedCount: number; totalBytes: number; uploadedKeys: string[] }> {
    const { client, bucket } = getR2Client();
    const cleanPrefix = cleanKey(r2Prefix).replace(/\/+$/, '');
    const files = await walkFilesRecursively(localDir);
    const uploadedKeys: string[] = [];
    let totalBytes = 0;
    let cursor = 0;

    const workers = Array.from({ length: Math.max(1, Math.min(concurrency, files.length)) }, async () => {
        while (cursor < files.length) {
            const idx = cursor++;
            const file = files[idx];
            const rel = path.relative(localDir, file).split(path.sep).join('/');
            const key = `${cleanPrefix}/${rel}`;
            const stat = await fs.promises.stat(file);
            const contentType = mimeTypeForMediaFilename(file);
            const cacheControl = file.endsWith('.m3u8')
                ? 'public, max-age=300'
                : 'public, max-age=31536000, immutable';

            await client.send(
                new PutObjectCommand({
                    Bucket: bucket,
                    Key: key,
                    Body: await fs.promises.readFile(file),
                    ContentType: contentType,
                    CacheControl: cacheControl,
                })
            );
            totalBytes += stat.size;
            uploadedKeys.push(key);
        }
    });

    await Promise.all(workers);
    return { uploadedCount: uploadedKeys.length, totalBytes, uploadedKeys };
}

/**
 * Downloads fMP4 HLS segments (`init.mp4` + `seg_*.m4s`) concurrently for a variant (e.g. `1080p`,
 * falling back to `360p`) and remuxes via `ffmpeg -c copy -movflags +faststart` into one MP4.
 */
export async function materializeHlsToMp4(
    hlsMasterKeyOrUrl: string,
    destMp4Path: string,
    preferredVariants: string[] = ['1080p', '360p']
): Promise<string> {
    let key = String(hlsMasterKeyOrUrl || '').trim();
    const base = publicBaseUrl();
    if (base && key.startsWith(`${base}/`)) key = key.slice(base.length + 1);
    key = cleanKey(key);
    const basePrefix = key.endsWith('/master.m3u8')
        ? key.slice(0, -'/master.m3u8'.length)
        : path.posix.dirname(key);

    let chosenObjects: Array<{ key: string }> = [];
    for (const variant of preferredVariants) {
        const objs = await listR2KeysByPrefix(`${basePrefix}/${variant}/`);
        const segs = objs.filter((o) => o.key.endsWith('.m4s') || o.key.endsWith('init.mp4'));
        if (segs.length > 0) {
            chosenObjects = segs;
            break;
        }
    }
    if (!chosenObjects.length) {
        throw new Error(`No HLS fMP4 segments found under ${basePrefix}`);
    }

    const workDir = `${destMp4Path}.hls_tmp_${Date.now()}`;
    await fs.promises.mkdir(workDir, { recursive: true });
    try {
        const sorted = [...chosenObjects].sort((a, b) => {
            const aInit = a.key.endsWith('init.mp4') ? 0 : 1;
            const bInit = b.key.endsWith('init.mp4') ? 0 : 1;
            if (aInit !== bInit) return aInit - bInit;
            return a.key.localeCompare(b.key);
        });

        const localParts: string[] = new Array(sorted.length);
        let cursor = 0;
        await Promise.all(
            Array.from({ length: Math.min(8, sorted.length) }, async () => {
                while (cursor < sorted.length) {
                    const idx = cursor++;
                    const obj = sorted[idx];
                    const localPart = path.join(workDir, `${String(idx).padStart(5, '0')}_${path.basename(obj.key)}`);
                    await downloadR2ObjectToFile(obj.key, localPart);
                    localParts[idx] = localPart;
                }
            })
        );

        const concatPath = path.join(workDir, 'combined.mp4');
        const ws = fs.createWriteStream(concatPath);
        for (const p of localParts) {
            const buf = await fs.promises.readFile(p);
            ws.write(buf);
        }
        await new Promise<void>((resolve, reject) => {
            ws.on('finish', resolve).on('error', reject);
            ws.end();
        });

        await fs.promises.mkdir(path.dirname(destMp4Path), { recursive: true });
        await new Promise<void>((resolve, reject) => {
            const proc = spawn('ffmpeg', ['-y', '-i', concatPath, '-c', 'copy', '-movflags', '+faststart', destMp4Path], {
                stdio: ['ignore', 'ignore', 'pipe'],
            });
            let stderr = '';
            proc.stderr?.on('data', (d) => (stderr = (stderr + d.toString()).slice(-800)));
            proc.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`ffmpeg remux failed: ${stderr}`))));
            proc.on('error', reject);
        });

        return destMp4Path;
    } finally {
        await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
    }
}
