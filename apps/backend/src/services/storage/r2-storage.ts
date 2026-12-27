/**
 * Shared Cloudflare R2 storage helper for apps/backend.
 * Uses @aws-sdk/client-s3 and @aws-sdk/lib-storage (no external @workspace/integrations dependency).
 * Missing credentials fail loudly with StorageNotConfiguredError (503 STORAGE_UNAVAILABLE).
 */
import crypto from 'crypto';
import fs from 'fs';
import {
    AbortMultipartUploadCommand,
    CompleteMultipartUploadCommand,
    CreateMultipartUploadCommand,
    DeleteObjectCommand,
    GetObjectCommand,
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
    method: 'PUT' | 'POST';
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

/**
 * Generates an AWS Signature V4 presigned PUT URL directly targeting Cloudflare R2.
 * Allows up to 300 MB video uploads directly to R2 without hitting Cloudflare CDN's 100 MB API proxy cap.
 */
export function createR2PresignedPutUrl(key: string, expiresInSec = 900): { uploadUrl: string; publicUrl: string; key: string } {
    return presignR2Request({ method: 'PUT', key, expiresInSec });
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
