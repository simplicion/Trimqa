import path from 'path';
import fs from 'fs';
import { AsyncLocalStorage } from 'async_hooks';

// Robust multi-path environment loader so Prisma always finds DATABASE_URL
// regardless of whether executed from workspace root, app folder, or PM2 daemon
try {
  const dotenv = require('dotenv');
  const candidateEnvPaths = [
    path.resolve(process.cwd(), '.env'),
    path.resolve(process.cwd(), 'apps/backend/.env'),
    path.resolve(process.cwd(), 'apps/180-social-studio-backend/.env'),
    path.resolve(__dirname, '../../../.env'),
    path.resolve(__dirname, '../../../../.env'),
    path.resolve(__dirname, '../../../apps/backend/.env'),
    path.resolve(__dirname, '../../../apps/180-social-studio-backend/.env'),
  ];
  for (const envPath of candidateEnvPaths) {
    if (fs.existsSync(envPath)) {
      dotenv.config({ path: envPath });
      if (process.env.DATABASE_URL && process.env.DATABASE_URL.trim().length > 0) {
        break;
      }
    }
  }
} catch (_) {}

// If DATABASE_URL is not provided or empty, supply a safe fallback URL
// to prevent PrismaClient from crashing during initialization
if (!process.env.DATABASE_URL || process.env.DATABASE_URL.trim().length === 0) {
  process.env.DATABASE_URL = 'postgresql://pitchin_admin:dummy_local_pass@localhost:5432/180socialstudio_db?sslmode=disable';
}

/**
 * Ensures every Prisma client process bounds its Postgres connection pool so clustered
 * PM2 instances + workers stay safely inside RDS db.t4g.micro (~100 connection ceiling).
 */
export function buildBoundedDatabaseUrl(rawUrl: string): string {
  const trimmed = String(rawUrl || '').trim();
  if (!trimmed) return trimmed;
  try {
    const u = new URL(trimmed);
    const overrideLimit = process.env.PRISMA_CONNECTION_LIMIT?.trim();
    const existingLimit = u.searchParams.get('connection_limit');
    if (overrideLimit) {
      u.searchParams.set('connection_limit', overrideLimit);
    } else if (!existingLimit || Number(existingLimit) > 12) {
      u.searchParams.set('connection_limit', process.env.NODE_ENV === 'production' ? '10' : '8');
    }
    if (!u.searchParams.has('pool_timeout')) {
      u.searchParams.set('pool_timeout', process.env.PRISMA_POOL_TIMEOUT?.trim() || '15');
    }
    return u.toString();
  } catch {
    return trimmed;
  }
}

const EFFECTIVE_DATABASE_URL = buildBoundedDatabaseUrl(process.env.DATABASE_URL);

import { PrismaClient, Prisma } from '../generated/client';

export { PrismaClient, Prisma };
export * from './cache';
export * from './locks';

export const requestContext = new AsyncLocalStorage<{ userId?: string, [key: string]: any }>();

export const SAFE_QUERY_LIMIT = 100;
export const MAX_ALLOWED_TAKE = 500;

const globalForPrisma = globalThis as unknown as {
  socialStudioPrisma: PrismaClient | undefined;
};

export const prisma =
  globalForPrisma.socialStudioPrisma ??
  new PrismaClient({
    datasources: EFFECTIVE_DATABASE_URL
      ? { db: { url: EFFECTIVE_DATABASE_URL } }
      : undefined,
    log: process.env.NODE_ENV === 'development' ? ['warn', 'error'] : ['error'],
  });

if (process.env.NODE_ENV !== 'production') {
  globalForPrisma.socialStudioPrisma = prisma;
}

/**
 * The unscoped client. Code ported from the larger workspace imports it as `basePrisma` (the website builder's
 * business context and domain registry); it was never exported here, so those calls threw "Cannot read properties
 * of undefined". `prisma` above is already unscoped, so both names are the same client.
 */
export const basePrisma = prisma;

export function getUserPrisma(): PrismaClient {
  return prisma;
}

export default prisma;

