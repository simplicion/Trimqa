/**
 * Mandatory Cross-Project & Multi-Tenant Security Isolation Tests for YouTube.
 * Run: npx tsx --test --test-force-exit packages/domains/social-media/test/youtube/youtube-cross-project-security.test.ts
 */

import test from 'node:test';
import assert from 'node:assert/strict';
import { prisma } from '@workspace/db';
import { YouTubePublishingTools, YouTubeIntegrationError, YouTubeProviderFactory } from '../../src/youtube';
import { setPublishingDb } from '../../src/publishing/http';

process.env.YOUTUBE_PROVIDER_MODE = 'mock';

test('MANDATORY SECURITY: Project A cannot publish using Project B YouTube channel', async () => {
    const prevMode = process.env.YOUTUBE_PROVIDER_MODE;
    const prevNodeEnv = process.env.NODE_ENV;
    process.env.NODE_ENV = 'test';
    process.env.YOUTUBE_PROVIDER_MODE = 'mock';
    setPublishingDb(null);
    YouTubeProviderFactory.reset();
    const userId = `user_${Date.now()}`;
    const projectA = `proj_A_${Date.now()}`;
    const projectB = `proj_B_${Date.now()}`;

    // Mock Prisma findFirst to simulate Project A and Project B accounts
    const originalFindFirst = (prisma as any).socialAccount.findFirst;
    const originalProjectFindFirst = (prisma as any).project.findFirst;
    const originalCredFindUnique = (prisma as any).socialAccountCredential?.findUnique;

    try {
        if ((prisma as any).socialAccountCredential) {
            (prisma as any).socialAccountCredential.findUnique = async () => null;
        }
        (prisma as any).socialAccount.findFirst = async (args: any) => {
            const { id, userId: uId, projectId: pId } = args.where;
            // Channel B belongs exclusively to Project B
            if (id === 'channel_B' && pId === projectB && uId === userId) {
                return {
                    id: 'channel_B',
                    userId,
                    projectId: projectB,
                    platform: 'youtube',
                    platformAccountId: 'UC_channel_B',
                    accountName: 'Company B YouTube Channel',
                    username: '@comp_b',
                    scopes: [
                        'https://www.googleapis.com/auth/youtube.upload',
                        'https://www.googleapis.com/auth/youtube.readonly',
                        'https://www.googleapis.com/auth/youtube.force-ssl',
                    ],
                    isActive: true,
                    reauthRequired: false,
                };
            }
            // Channel A belongs exclusively to Project A
            if (id === 'channel_A' && pId === projectA && uId === userId) {
                return {
                    id: 'channel_A',
                    userId,
                    projectId: projectA,
                    platform: 'youtube',
                    platformAccountId: 'UC_channel_A',
                    accountName: 'Company A YouTube Channel',
                    username: '@comp_a',
                    scopes: [
                        'https://www.googleapis.com/auth/youtube.upload',
                        'https://www.googleapis.com/auth/youtube.readonly',
                        'https://www.googleapis.com/auth/youtube.force-ssl',
                    ],
                    isActive: true,
                    reauthRequired: false,
                };
            }
            return null;
        };

        (prisma as any).project.findFirst = async (args: any) => ({
            id: args.where.id,
            userId: args.where.userId,
            socialSettings: { approvalRequired: true },
        });

        // 1. Cross-Project Publish Attempt: Project A attempts to publish using Channel B
        await assert.rejects(
            () => YouTubePublishingTools.uploadVideo(
                {
                    userId,
                    projectId: projectA, // Project A
                    socialAccountId: 'channel_B', // Channel B (Belongs to Project B)
                },
                {
                    title: 'Unauthorized cross-project upload attempt',
                    description: 'This must be strictly blocked.',
                    mediaUrl: 'https://cdn.test/leak.mp4',
                }
            ),
            (err: any) => {
                assert.ok(err instanceof YouTubeIntegrationError);
                assert.equal(err.code, 'YOUTUBE_NOT_CONNECTED');
                assert.equal(err.httpStatus, 404);
                return true;
            },
            'Project A must be strictly forbidden from publishing to Project B YouTube channel'
        );

        // 2. Cross-Project Read Attempt: Project B attempts to read Channel A details
        await assert.rejects(
            () => YouTubePublishingTools.getChannel({
                userId,
                projectId: projectB, // Project B
                socialAccountId: 'channel_A', // Channel A (Belongs to Project A)
            }),
            (err: any) => {
                assert.ok(err instanceof YouTubeIntegrationError);
                assert.equal(err.code, 'YOUTUBE_NOT_CONNECTED');
                assert.equal(err.httpStatus, 404);
                return true;
            },
            'Project B must be strictly forbidden from reading Project A YouTube channel'
        );

        // 3. Cross-Tenant Attempt: Another company attempts to access Channel A
        await assert.rejects(
            () => YouTubePublishingTools.getChannel({
                userId: 'foreign_user',
                projectId: projectA,
                socialAccountId: 'channel_A',
            }),
            (err: any) => {
                assert.ok(err instanceof YouTubeIntegrationError);
                assert.equal(err.code, 'YOUTUBE_NOT_CONNECTED');
                return true;
            },
            'Foreign tenant must never access another company YouTube channel'
        );

        // 4. Authorized Project Publish: Project A publishing through Channel A succeeds
        const legitimatePost = await YouTubePublishingTools.uploadVideo(
            {
                userId,
                projectId: projectA,
                socialAccountId: 'channel_A',
            },
            {
                title: 'Legitimate Project A YouTube Video',
                description: 'Uploaded securely with proper isolation.',
                mediaUrl: 'https://cdn.test/legit.mp4',
            }
        );
        assert.ok(legitimatePost.videoId);
        assert.ok(legitimatePost.liveUrl);

    } finally {
        (prisma as any).socialAccount.findFirst = originalFindFirst;
        (prisma as any).project.findFirst = originalProjectFindFirst;
        if ((prisma as any).socialAccountCredential && originalCredFindUnique) {
            (prisma as any).socialAccountCredential.findUnique = originalCredFindUnique;
        }
        if (prevMode === undefined) delete process.env.YOUTUBE_PROVIDER_MODE;
        else process.env.YOUTUBE_PROVIDER_MODE = prevMode;
        if (prevNodeEnv === undefined) delete process.env.NODE_ENV;
        else process.env.NODE_ENV = prevNodeEnv;
        YouTubeProviderFactory.reset();
    }
});

test('MANDATORY SECURITY: AI agent cannot bypass MANUAL autonomy mode to auto-publish', async () => {
    const prevMode = process.env.YOUTUBE_PROVIDER_MODE;
    const prevNodeEnv = process.env.NODE_ENV;
    process.env.NODE_ENV = 'test';
    process.env.YOUTUBE_PROVIDER_MODE = 'mock';
    setPublishingDb(null);
    YouTubeProviderFactory.reset();
    const originalFindFirst = (prisma as any).socialAccount.findFirst;
    const originalProjectFindFirst = (prisma as any).project.findFirst;
    const originalCredFindUnique = (prisma as any).socialAccountCredential?.findUnique;

    try {
        if ((prisma as any).socialAccountCredential) {
            (prisma as any).socialAccountCredential.findUnique = async () => null;
        }
        (prisma as any).socialAccount.findFirst = async () => ({
            id: 'channel_manual',
            userId: 'user_1',
            projectId: 'project_manual',
            platform: 'youtube',
            platformAccountId: 'UC_manual_channel',
            accountName: '180 Official',
            username: '@180official',
            scopes: ['https://www.googleapis.com/auth/youtube.upload'],
            isActive: true,
            reauthRequired: false,
        });

        (prisma as any).project.findFirst = async () => ({
            id: 'project_manual',
            userId: 'user_1',
            socialSettings: { approvalRequired: true },
        });

        // Automated AI agent attempts to publish while project is in MANUAL autonomy mode
        await assert.rejects(
            () => YouTubePublishingTools.uploadVideo(
                {
                    userId: 'user_1',
                    projectId: 'project_manual',
                    socialAccountId: 'channel_manual',
                    autonomyMode: 'MANUAL',
                    isAiAgent: true,
                },
                {
                    title: 'Automated video attempt without human review',
                    description: 'Should be blocked.',
                    mediaUrl: 'https://cdn.test/auto.mp4',
                }
            ),
            (err: any) => {
                assert.ok(err instanceof YouTubeIntegrationError);
                assert.equal(err.code, 'YOUTUBE_PERMISSION_DENIED');
                assert.equal(err.httpStatus, 403);
                return true;
            },
            'AI automated agent must be blocked when autonomy mode is MANUAL'
        );
    } finally {
        (prisma as any).socialAccount.findFirst = originalFindFirst;
        (prisma as any).project.findFirst = originalProjectFindFirst;
        if ((prisma as any).socialAccountCredential && originalCredFindUnique) {
            (prisma as any).socialAccountCredential.findUnique = originalCredFindUnique;
        }
        if (prevMode === undefined) delete process.env.YOUTUBE_PROVIDER_MODE;
        else process.env.YOUTUBE_PROVIDER_MODE = prevMode;
        if (prevNodeEnv === undefined) delete process.env.NODE_ENV;
        else process.env.NODE_ENV = prevNodeEnv;
        YouTubeProviderFactory.reset();
    }
});
