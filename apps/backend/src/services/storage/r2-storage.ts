/**
 * Shared Cloudflare R2 storage helper for apps/backend.
 * Uses @aws-sdk/client-s3 and @aws-sdk/lib-storage (no external @workspace/integrations dependency).
 * Missing credentials fail loudly with StorageNotConfiguredError (503 STORAGE_UNAVAILABLE).
 */
import fs from 'fs';
import { DeleteObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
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
