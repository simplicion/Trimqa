/**
 * Mandatory Cross-Project & Multi-Tenant Security Isolation Tests for LinkedIn.
 * Run: npx tsx --test --test-force-exit packages/domains/social-media/test/linkedin/linkedin-cross-project-security.test.ts
 */

import test from 'node:test';
import assert from 'node:assert/strict';
import { prisma } from '@workspace/db';
import { LinkedInPublishingTools, LinkedInIntegrationError, LinkedInProviderFactory } from '../../src/linkedin';
import { setPublishingDb } from '../../src/publishing/http';

process.env.LINKEDIN_PROVIDER_MODE = 'mock';

test('MANDATORY SECURITY: Project A cannot publish using Project B LinkedIn account', async () => {
    const prevMode = process.env.LINKEDIN_PROVIDER_MODE;
    const prevNodeEnv = process.env.NODE_ENV;
    process.env.NODE_ENV = 'test';
    process.env.LINKEDIN_PROVIDER_MODE = 'mock';
    setPublishingDb(null);
    LinkedInProviderFactory.reset();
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
            // Account B belongs exclusively to Project B
            if (id === 'account_B' && pId === projectB && uId === userId) {
                return {
                    id: 'account_B',
                    userId,
                    projectId: projectB,
                    platform: 'linkedin',
                    platformAccountId: 'urn:li:organization:corp_B',
                    accountName: 'Company B LinkedIn',
                    username: 'company_b',
                    scopes: ['openid', 'profile', 'w_organization_social'],
                    isActive: true,
                    reauthRequired: false,
                };
            }
            // Account A belongs exclusively to Project A
            if (id === 'account_A' && pId === projectA && uId === userId) {
                return {
                    id: 'account_A',
                    userId,
                    projectId: projectA,
                    platform: 'linkedin',
                    platformAccountId: 'urn:li:organization:corp_A',
                    accountName: 'Company A LinkedIn',
                    username: 'company_a',
                    scopes: ['openid', 'profile', 'w_organization_social'],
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

        // 1. Cross-Project Publish Attempt: Project A attempts to publish using Account B
        await assert.rejects(
            () => LinkedInPublishingTools.createPost(
                {
                    userId,
                    projectId: projectA, // Project A
                    socialAccountId: 'account_B', // Account B (Belongs to Project B)
                },
                {
                    text: 'Malicious cross-project publish attempt',
                    format: 'text',
                }
            ),
            (err: any) => {
                assert.ok(err instanceof LinkedInIntegrationError);
                assert.equal(err.code, 'SOCIAL_ACCOUNT_NOT_CONNECTED');
                assert.equal(err.httpStatus, 404);
                return true;
            },
            'Project A must be strictly forbidden from publishing to Project B LinkedIn account'
        );

        // 2. Cross-Project Read Attempt: Project B attempts to read Account A details
        await assert.rejects(
            () => LinkedInPublishingTools.getAccount({
                userId,
                projectId: projectB, // Project B
                socialAccountId: 'account_A', // Account A (Belongs to Project A)
            }),
            (err: any) => {
                assert.ok(err instanceof LinkedInIntegrationError);
                assert.equal(err.code, 'SOCIAL_ACCOUNT_NOT_CONNECTED');
                assert.equal(err.httpStatus, 404);
                return true;
            },
            'Project B must be strictly forbidden from reading Project A LinkedIn account'
        );

        // 3. Cross-Tenant Attempt: Another company attempts to access Account A
        await assert.rejects(
            () => LinkedInPublishingTools.getAccount({
                userId: 'foreign_user',
                projectId: projectA,
                socialAccountId: 'account_A',
            }),
            (err: any) => {
                assert.ok(err instanceof LinkedInIntegrationError);
                assert.equal(err.code, 'SOCIAL_ACCOUNT_NOT_CONNECTED');
                return true;
            },
            'Foreign tenant must never access another company LinkedIn account'
        );

        // 4. Authorized Project Publish: Project A publishing through Account A succeeds
        const legitimatePost = await LinkedInPublishingTools.createPost(
            {
                userId,
                projectId: projectA,
                socialAccountId: 'account_A',
            },
            {
                text: 'Legitimate Project A post',
                format: 'text',
            }
        );
        assert.equal(legitimatePost.state, 'published');
        assert.ok(legitimatePost.activityUrn);

    } finally {
        (prisma as any).socialAccount.findFirst = originalFindFirst;
        (prisma as any).project.findFirst = originalProjectFindFirst;
        if ((prisma as any).socialAccountCredential && originalCredFindUnique) {
            (prisma as any).socialAccountCredential.findUnique = originalCredFindUnique;
        }
        if (prevMode === undefined) delete process.env.LINKEDIN_PROVIDER_MODE;
        else process.env.LINKEDIN_PROVIDER_MODE = prevMode;
        if (prevNodeEnv === undefined) delete process.env.NODE_ENV;
        else process.env.NODE_ENV = prevNodeEnv;
        LinkedInProviderFactory.reset();
    }
});

test('MANDATORY SECURITY: AI agent cannot bypass MANUAL autonomy mode to auto-publish', async () => {
    const prevMode = process.env.LINKEDIN_PROVIDER_MODE;
    const prevNodeEnv = process.env.NODE_ENV;
    process.env.NODE_ENV = 'test';
    process.env.LINKEDIN_PROVIDER_MODE = 'mock';
    setPublishingDb(null);
    LinkedInProviderFactory.reset();
    const originalFindFirst = (prisma as any).socialAccount.findFirst;
    const originalProjectFindFirst = (prisma as any).project.findFirst;
    const originalCredFindUnique = (prisma as any).socialAccountCredential?.findUnique;

    try {
        if ((prisma as any).socialAccountCredential) {
            (prisma as any).socialAccountCredential.findUnique = async () => null;
        }
        (prisma as any).socialAccount.findFirst = async () => ({
            id: 'account_manual',
            userId: 'user_1',
            projectId: 'project_manual',
            platform: 'linkedin',
            platformAccountId: 'urn:li:organization:18099001',
            accountName: '180 Global',
            username: '180global',
            scopes: ['openid', 'profile', 'w_organization_social'],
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
            () => LinkedInPublishingTools.createPost(
                {
                    userId: 'user_1',
                    projectId: 'project_manual',
                    socialAccountId: 'account_manual',
                    autonomyMode: 'MANUAL',
                    ...({ isAiAgent: true } as any),
                },
                {
                    text: 'Automated post attempt without human review',
                    format: 'text',
                }
            ),
            (err: any) => {
                assert.ok(err instanceof LinkedInIntegrationError);
                assert.equal(err.code, 'CAPABILITY_NOT_GRANTED');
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
        if (prevMode === undefined) delete process.env.LINKEDIN_PROVIDER_MODE;
        else process.env.LINKEDIN_PROVIDER_MODE = prevMode;
        if (prevNodeEnv === undefined) delete process.env.NODE_ENV;
        else process.env.NODE_ENV = prevNodeEnv;
        LinkedInProviderFactory.reset();
    }
});
