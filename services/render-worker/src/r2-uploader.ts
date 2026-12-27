import fs from 'fs';
import { DeleteObjectCommand, GetObjectCommand, S3Client } from '@aws-sdk/client-s3';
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
