import fs from 'fs';
import path from 'path';
import { spawn } from 'child_process';
import {
    DeleteObjectCommand,
    DeleteObjectsCommand,
    GetObjectCommand,
    ListObjectsV2Command,
    PutObjectCommand,
    S3Client,
} from '@aws-sdk/client-s3';
import { Upload } from '@aws-sdk/lib-storage';

interface R2Config {
    endpoint: string;
    accessKeyId: string;
    secretAccessKey: string;
    bucket: string;
    publicBaseUrl: string | null;
}

function readR2Config(): R2Config {
    const env = process.env;
    const endpoint = (env.CLOUDFLARE_R2_ENDPOINT || env.R2_ENDPOINT || '').trim();
    const accessKeyId = (env.CLOUDFLARE_R2_ACCESS_KEY_ID || env.R2_ACCESS_KEY || '').trim();
    const secretAccessKey = (env.CLOUDFLARE_R2_SECRET_ACCESS_KEY || env.R2_SECRET_KEY || '').trim();
    const bucket = (env.CLOUDFLARE_R2_BUCKET_NAME || env.R2_BUCKET_NAME || '').trim();
    const publicRaw = (env.CLOUDFLARE_R2_PUBLIC_URL || env.R2_PUBLIC_URL || env.REELS_CDN_URL || '').trim();
    if (!endpoint || !accessKeyId || !secretAccessKey || !bucket) {
        throw new Error('R2 storage credentials are required by render-worker.');
    }
    return {
        endpoint: endpoint.replace(/\/+$/, ''),
        accessKeyId,
        secretAccessKey,
        bucket,
        publicBaseUrl: publicRaw ? publicRaw.replace(/\/+$/, '') : null,
    };
}

let cachedClient: S3Client | null = null;
function getClient(cfg: R2Config): S3Client {
    if (!cachedClient) {
        cachedClient = new S3Client({
            region: 'auto',
            endpoint: cfg.endpoint,
            credentials: { accessKeyId: cfg.accessKeyId, secretAccessKey: cfg.secretAccessKey },
            maxAttempts: 3,
        });
    }
    return cachedClient;
}

export async function uploadArtifactToR2(filePath: string, key: string, contentType: string): Promise<{ key: string; url: string; sizeBytes: number }> {
    const cfg = readR2Config();
    const client = getClient(cfg);
    const normalized = key.replace(/^\/+/, '');
    const stat = await fs.promises.stat(filePath);

    await new Upload({
        client,
        params: {
            Bucket: cfg.bucket,
            Key: normalized,
            Body: fs.createReadStream(filePath),
            ContentType: contentType,
            CacheControl: 'public, max-age=31536000, immutable',
        },
        queueSize: 4,
        partSize: 8 * 1024 * 1024,
    }).done();

    const url = cfg.publicBaseUrl
        ? `${cfg.publicBaseUrl}/${normalized}`
        : `${cfg.endpoint}/${cfg.bucket}/${normalized}`;

    return { key: normalized, url, sizeBytes: stat.size };
}

export async function downloadArtifactFromR2(key: string, destPath: string): Promise<void> {
    const cfg = readR2Config();
    const client = getClient(cfg);
    const res = await client.send(
        new GetObjectCommand({
            Bucket: cfg.bucket,
            Key: key.replace(/^\/+/, ''),
        })
    );
    if (!res.Body) {
        throw new Error(`Empty R2 body for key ${key}`);
    }
    const writeStream = fs.createWriteStream(destPath);
    await new Promise<void>((resolve, reject) => {
        (res.Body as NodeJS.ReadableStream).pipe(writeStream).on('finish', resolve).on('error', reject);
    });
}

export async function deleteArtifactFromR2(key: string): Promise<void> {
    const cfg = readR2Config();
    const client = getClient(cfg);
    const normalized = key.replace(/^\/+/, '');
    if (!normalized) return;
    await client.send(
        new DeleteObjectCommand({
            Bucket: cfg.bucket,
            Key: normalized,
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

export async function listArtifactsByPrefix(
    prefix: string,
    opts?: { olderThanMs?: number }
): Promise<Array<{ key: string; size: number; lastModified?: Date }>> {
    const cfg = readR2Config();
    const client = getClient(cfg);
    const normalized = prefix.replace(/^\/+/, '');
    if (!normalized) return [];
    const results: Array<{ key: string; size: number; lastModified?: Date }> = [];
    let continuationToken: string | undefined;
    const cutoff = opts?.olderThanMs ? Date.now() - opts.olderThanMs : null;

    do {
        const res = await client.send(
            new ListObjectsV2Command({
                Bucket: cfg.bucket,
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
    const cfg = readR2Config();
    const client = getClient(cfg);
    const objects = await listArtifactsByPrefix(prefix);
    if (!objects.length) return 0;

    let deleted = 0;
    for (let i = 0; i < objects.length; i += 1000) {
        const batch = objects.slice(i, i + 1000).map((o) => ({ Key: o.key }));
        await client.send(
            new DeleteObjectsCommand({
                Bucket: cfg.bucket,
                Delete: { Objects: batch, Quiet: true },
            })
        );
        deleted += batch.length;
    }
    return deleted;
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
): Promise<{ uploadedCount: number; totalBytes: number; uploadedKeys: string[]; baseUrl: string }> {
    const cfg = readR2Config();
    const client = getClient(cfg);
    const cleanPrefix = r2Prefix.replace(/^\/+/, '').replace(/\/+$/, '');
    const files = await walkFilesRecursively(localDir);
    const uploadedKeys: string[] = [];
    let totalBytes = 0;
    let cursor = 0;

    await Promise.all(
        Array.from({ length: Math.max(1, Math.min(concurrency, files.length)) }, async () => {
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
                        Bucket: cfg.bucket,
                        Key: key,
                        Body: await fs.promises.readFile(file),
                        ContentType: contentType,
                        CacheControl: cacheControl,
                    })
                );
                totalBytes += stat.size;
                uploadedKeys.push(key);
            }
        })
    );

    const baseUrl = cfg.publicBaseUrl
        ? `${cfg.publicBaseUrl}/${cleanPrefix}`
        : `${cfg.endpoint}/${cfg.bucket}/${cleanPrefix}`;
    return { uploadedCount: uploadedKeys.length, totalBytes, uploadedKeys, baseUrl };
}

export async function materializeHlsToMp4(
    hlsMasterKeyOrUrl: string,
    destMp4Path: string,
    preferredVariants: string[] = ['1080p', '360p']
): Promise<string> {
    const cfg = readR2Config();
    let key = String(hlsMasterKeyOrUrl || '').trim();
    if (cfg.publicBaseUrl && key.startsWith(`${cfg.publicBaseUrl}/`)) {
        key = key.slice(cfg.publicBaseUrl.length + 1);
    } else if (/^https?:\/\//i.test(key)) {
        try {
            key = new URL(key).pathname.replace(/^\/+/, '');
            if (key.startsWith(`${cfg.bucket}/`)) {
                key = key.slice(cfg.bucket.length + 1);
            }
        } catch {
            // Keep original value if URL parsing fails
        }
    }
    key = key.replace(/^\/+/, '');
    const basePrefix = key.endsWith('/master.m3u8')
        ? key.slice(0, -'/master.m3u8'.length)
        : path.posix.dirname(key);

    let chosenObjects: Array<{ key: string }> = [];
    for (const variant of preferredVariants) {
        const objs = await listArtifactsByPrefix(`${basePrefix}/${variant}/`);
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
                    await downloadArtifactFromR2(obj.key, localPart);
                    localParts[idx] = localPart;
                }
            })
        );

        const concatPath = path.join(workDir, 'combined.mp4');
        const ws = fs.createWriteStream(concatPath);
        for (const p of localParts) {
            ws.write(await fs.promises.readFile(p));
        }
        await new Promise<void>((resolve, reject) => {
            ws.on('finish', resolve).on('error', reject);
            ws.end();
        });

        const destDir = path.dirname(destMp4Path);
        const destFile = path.basename(destMp4Path);
        await fs.promises.mkdir(destDir, { recursive: true });
        const ffmpegBin = (process.env.FFMPEG_PATH || 'ffmpeg').trim() || 'ffmpeg';
        const runRemux = (bin: string, args: string[]) =>
            new Promise<void>((resolve, reject) => {
                const proc = spawn(bin, args, { stdio: ['ignore', 'ignore', 'pipe'] });
                let stderr = '';
                proc.stderr?.on('data', (d) => (stderr = (stderr + d.toString()).slice(-800)));
                proc.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`ffmpeg remux failed: ${stderr}`))));
                proc.on('error', reject);
            });

        try {
            await runRemux(ffmpegBin, ['-y', '-i', concatPath, '-c', 'copy', '-movflags', '+faststart', destMp4Path]);
        } catch (err: any) {
            if (err?.code === 'ENOENT') {
                const sandboxImage = (process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest').trim();
                await runRemux('docker', [
                    'run',
                    '--rm',
                    '--entrypoint',
                    'ffmpeg',
                    '-v',
                    `${workDir}:/hls_work:ro`,
                    '-v',
                    `${destDir}:/hls_dest`,
                    sandboxImage,
                    '-y',
                    '-i',
                    '/hls_work/combined.mp4',
                    '-c',
                    'copy',
                    '-movflags',
                    '+faststart',
                    `/hls_dest/${destFile}`,
                ]);
            } else {
                throw err;
            }
        }

        return destMp4Path;
    } finally {
        await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
    }
}
