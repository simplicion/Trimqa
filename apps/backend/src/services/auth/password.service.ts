import crypto from 'crypto';

const KEY_LEN = 64;

export interface PasswordValidationResult {
    valid: boolean;
    errors: string[];
}

export function validateGuidedPassword(password: unknown): PasswordValidationResult {
    const errors: string[] = [];
    if (typeof password !== 'string' || password.length === 0) {
        return { valid: false, errors: ['Password is required'] };
    }
    if (password.length < 8) errors.push('Password must be at least 8 characters');
    if (password.length > 128) errors.push('Password must be at most 128 characters');
    if (!/[A-Za-z]/.test(password)) errors.push('Password must contain at least 1 letter');
    if (!/[0-9]/.test(password)) errors.push('Password must contain at least 1 number');
    return { valid: errors.length === 0, errors };
}

export function hashPassword(password: string): string {
    const salt = crypto.randomBytes(16).toString('hex');
    const derived = crypto.scryptSync(password, salt, KEY_LEN).toString('hex');
    return `scrypt$${salt}$${derived}`;
}

export function verifyPassword(password: string, storedHash?: string | null): boolean {
    if (!password || !storedHash || typeof storedHash !== 'string') return false;
    const parts = storedHash.split('$');
    if (parts.length !== 3 || parts[0] !== 'scrypt') return false;
    const [, salt, expectedHex] = parts;
    if (!salt || !expectedHex) return false;
    try {
        const expected = Buffer.from(expectedHex, 'hex');
        const actual = crypto.scryptSync(password, salt, expected.length);
        if (actual.length !== expected.length) return false;
        return crypto.timingSafeEqual(actual, expected);
    } catch {
        return false;
    }
}
