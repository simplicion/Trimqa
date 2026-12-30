import crypto from 'crypto';
import { prisma } from '@workspace/db';
import { redis } from '../../config/redis';
import type { OtpPurpose } from './auth-email.service';

const OTP_TTL_MS = 10 * 60 * 1000;
const RESEND_COOLDOWN_MS = 45 * 1000;
const MAX_ATTEMPTS = 5;

interface MemoryOtpRecord {
    id: string;
    email: string;
    purpose: OtpPurpose;
    codeHash: string;
    attempts: number;
    expiresAt: Date;
    consumedAt: Date | null;
    createdAt: Date;
}

const memoryOtps = new Map<string, MemoryOtpRecord>();

export function clearMemoryOtpStore(): void {
    memoryOtps.clear();
}

export class OtpError extends Error {
    statusCode: number;
    code: string;
    retryAfterSec?: number;
    constructor(message: string, code: string, statusCode = 400, retryAfterSec?: number) {
        super(message);
        this.name = 'OtpError';
        this.code = code;
        this.statusCode = statusCode;
        this.retryAfterSec = retryAfterSec;
    }
}

function hashOtp(email: string, purpose: OtpPurpose, otp: string): string {
    const secret = process.env.JWT_SECRET || process.env.JWT_ACCESS_SECRET || 'trimqa_otp_salt';
    return crypto
        .createHmac('sha256', secret)
        .update(`${email.toLowerCase()}:${purpose}:${otp}`)
        .digest('hex');
}

function storeKey(email: string, purpose: OtpPurpose): string {
    return `${purpose}:${email.toLowerCase()}`;
}

export async function issueOtp(
    rawEmail: string,
    purpose: OtpPurpose,
    opts?: { bypassCooldown?: boolean; dbClient?: any },
): Promise<{ otp: string; expiresInSec: number }> {
    const email = rawEmail.trim().toLowerCase();
    const db = (opts?.dbClient ?? prisma) as any;
    const now = new Date();
    const nowMs = now.getTime();

    if (!opts?.bypassCooldown) {
        let latestCreatedAtMs = 0;
        if (db?.authOtpCode?.findFirst) {
            try {
                const latest = await db.authOtpCode.findFirst({
                    where: { email, purpose, consumedAt: null },
                    orderBy: { createdAt: 'desc' },
                });
                if (latest?.createdAt) latestCreatedAtMs = new Date(latest.createdAt).getTime();
            } catch {}
        } else if (redis && redis.status === 'ready') {
            try {
                const raw = await redis.get(`auth:otp:${storeKey(email, purpose)}`);
                if (raw) latestCreatedAtMs = new Date(JSON.parse(raw).createdAt).getTime();
            } catch {}
        } else {
            const existing = memoryOtps.get(storeKey(email, purpose));
            if (existing && !existing.consumedAt) latestCreatedAtMs = existing.createdAt.getTime();
        }

        const elapsed = nowMs - latestCreatedAtMs;
        if (latestCreatedAtMs > 0 && elapsed < RESEND_COOLDOWN_MS) {
            const waitSec = Math.max(1, Math.ceil((RESEND_COOLDOWN_MS - elapsed) / 1000));
            throw new OtpError(
                `Please wait ${waitSec}s before requesting a new code.`,
                'OTP_COOLDOWN',
                429,
                waitSec,
            );
        }
    }

    const otp = crypto.randomInt(100000, 1000000).toString();
    const codeHash = hashOtp(email, purpose, otp);
    const expiresAt = new Date(nowMs + OTP_TTL_MS);

    if (db?.authOtpCode?.create) {
        await db.authOtpCode.updateMany?.({
            where: { email, purpose, consumedAt: null },
            data: { consumedAt: now },
        }).catch(() => {});
        await db.authOtpCode.create({
            data: {
                email,
                purpose,
                codeHash,
                attempts: 0,
                expiresAt,
            },
        });
    } else {
        const rec: MemoryOtpRecord = {
            id: crypto.randomUUID(),
            email,
            purpose,
            codeHash,
            attempts: 0,
            expiresAt,
            consumedAt: null,
            createdAt: now,
        };
        memoryOtps.set(storeKey(email, purpose), rec);
        if (redis && redis.status === 'ready') {
            await redis.set(`auth:otp:${storeKey(email, purpose)}`, JSON.stringify(rec), 'EX', 600).catch(() => {});
        }
    }

    return { otp, expiresInSec: Math.round(OTP_TTL_MS / 1000) };
}

export async function verifyOtp(
    rawEmail: string,
    purpose: OtpPurpose,
    rawOtp: string,
    opts?: { dbClient?: any },
): Promise<{ verified: true }> {
    const email = rawEmail.trim().toLowerCase();
    const otp = String(rawOtp || '').trim();
    if (!/^\d{6}$/.test(otp)) {
        throw new OtpError('Enter the 6-digit numeric verification code.', 'INVALID_OTP_FORMAT', 400);
    }

    const db = (opts?.dbClient ?? prisma) as any;
    const now = new Date();
    const candidateHash = hashOtp(email, purpose, otp);

    if (db?.authOtpCode?.findFirst) {
        const record = await db.authOtpCode.findFirst({
            where: { email, purpose, consumedAt: null },
            orderBy: { createdAt: 'desc' },
        });
        if (!record) {
            throw new OtpError('No active verification code found. Request a new code.', 'OTP_NOT_FOUND', 400);
        }
        if (new Date(record.expiresAt).getTime() <= now.getTime()) {
            await db.authOtpCode.update({ where: { id: record.id }, data: { consumedAt: now } }).catch(() => {});
            throw new OtpError('Verification code expired. Please request a new code.', 'OTP_EXPIRED', 400);
        }
        if (Number(record.attempts || 0) >= MAX_ATTEMPTS) {
            await db.authOtpCode.update({ where: { id: record.id }, data: { consumedAt: now } }).catch(() => {});
            throw new OtpError('Too many wrong attempts. Request a new verification code.', 'OTP_ATTEMPTS_EXCEEDED', 429);
        }

        const expectedBuf = Buffer.from(String(record.codeHash), 'hex');
        const actualBuf = Buffer.from(candidateHash, 'hex');
        const match = expectedBuf.length === actualBuf.length && crypto.timingSafeEqual(expectedBuf, actualBuf);
        if (!match) {
            // Atomic conditional increment so parallel brute-force attempts cannot exceed MAX_ATTEMPTS
            const incRes = await db.authOtpCode.updateMany({
                where: { id: record.id, consumedAt: null, attempts: { lt: MAX_ATTEMPTS } },
                data: { attempts: { increment: 1 } },
            }).catch(() => ({ count: 0 }));
            if (Number(incRes?.count || 0) === 0 || Number(record.attempts || 0) + 1 >= MAX_ATTEMPTS) {
                await db.authOtpCode.update({ where: { id: record.id }, data: { consumedAt: now } }).catch(() => {});
                throw new OtpError('Too many wrong attempts. Request a new verification code.', 'OTP_ATTEMPTS_EXCEEDED', 429);
            }
            throw new OtpError('Incorrect verification code. Please try again.', 'INVALID_OTP', 400);
        }

        // Atomic single-use OTP consumption so concurrent requests cannot reuse the same OTP
        const consumed = await db.authOtpCode.updateMany({
            where: { id: record.id, consumedAt: null, attempts: { lt: MAX_ATTEMPTS } },
            data: { consumedAt: now },
        });
        if (Number(consumed?.count ?? 1) === 0) {
            throw new OtpError('Verification code already used or locked. Request a new code.', 'OTP_ALREADY_USED', 400);
        }
        return { verified: true };
    }

    // Fallback Redis / Memory verification (for unit tests without authOtpCode table mock)
    const key = storeKey(email, purpose);
    let record: MemoryOtpRecord | null = memoryOtps.get(key) || null;
    if (!record && redis && redis.status === 'ready') {
        try {
            const raw = await redis.get(`auth:otp:${key}`);
            if (raw) record = JSON.parse(raw);
        } catch {}
    }

    if (!record || record.consumedAt) {
        throw new OtpError('No active verification code found. Request a new code.', 'OTP_NOT_FOUND', 400);
    }
    if (new Date(record.expiresAt).getTime() <= now.getTime()) {
        record.consumedAt = now;
        throw new OtpError('Verification code expired. Please request a new code.', 'OTP_EXPIRED', 400);
    }
    if (record.attempts >= MAX_ATTEMPTS) {
        record.consumedAt = now;
        throw new OtpError('Too many wrong attempts. Request a new verification code.', 'OTP_ATTEMPTS_EXCEEDED', 429);
    }

    const expectedBuf = Buffer.from(record.codeHash, 'hex');
    const actualBuf = Buffer.from(candidateHash, 'hex');
    const match = expectedBuf.length === actualBuf.length && crypto.timingSafeEqual(expectedBuf, actualBuf);
    if (!match) {
        record.attempts += 1;
        if (record.attempts >= MAX_ATTEMPTS) record.consumedAt = now;
        memoryOtps.set(key, record);
        throw new OtpError('Incorrect verification code. Please try again.', 'INVALID_OTP', 400);
    }

    record.consumedAt = now;
    memoryOtps.set(key, record);
    if (redis && redis.status === 'ready') {
        await redis.del(`auth:otp:${key}`).catch(() => {});
    }
    return { verified: true };
}
