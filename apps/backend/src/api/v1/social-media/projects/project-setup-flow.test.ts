import test from 'node:test';
import assert from 'node:assert/strict';

import { prisma, requestContext } from '@workspace/db';
import {
    SocialProjectService,
    BrandVoiceService,
    getProjectBrandConsciousness,
} from '@workspace/social-media';

function stubSetupFlowDb() {
    const projects = new Map<string, any>();
    const brandProfiles = new Map<string, any>();
    const user = {
        id: 'user_setup_1',
        email: 'setup@trimqa.app',
        trialEndDate: null,
        billingMetadata: {
            creatorPass: {
                plan: 'monthly',
                expiresAt: new Date(Date.now() + 30 * 86_400_000).toISOString(),
            },
        },
    };

    const pAny = prisma as any;
    const origProject = pAny.project;
    const origBrandVoice = pAny.brandVoiceProfile;
    const origUser = pAny.user;
    const origSocialAccount = pAny.socialAccount;

    const findProject = (id: string) => projects.get(id) ?? null;

    pAny.user = {
        findUnique: async ({ where }: any) => (where?.id === user.id ? user : null),
    };

    pAny.socialAccount = {
        updateMany: async () => ({ count: 0 }),
    };

    pAny.project = {
        count: async ({ where }: any) =>
            [...projects.values()].filter(
                (p) => p.userId === where.userId && p.deletedAt == null
            ).length,
        findMany: async ({ where }: any) =>
            [...projects.values()]
                .filter(
                    (p) =>
                        p.userId === where.userId &&
                        (!where.projectType || p.projectType === where.projectType) &&
                        p.deletedAt == null
                )
                .map((p) => ({
                    ...p,
                    socialAccounts: [],
                    brandVoiceProfile: brandProfiles.get(p.id) ?? null,
                    socialPosts: [],
                })),
        findUnique: async ({ where }: any) => findProject(where.id),
        findFirst: async ({ where }: any) => {
            const p = findProject(where.id);
            if (!p || p.userId !== where.userId || p.deletedAt != null) return null;
            return {
                ...p,
                socialAccounts: [],
                brandVoiceProfile: brandProfiles.get(p.id) ?? null,
                contentCalendars: [],
                socialPosts: [],
                socialConversations: [],
            };
        },
        create: async ({ data }: any) => {
            const id = `proj_${projects.size + 1}`;
            const now = new Date();
            const created = {
                id,
                ...data,
                deletedAt: null,
                createdAt: now,
                updatedAt: now,
            };
            projects.set(id, created);
            return created;
        },
        update: async ({ where, data }: any) => {
            const existing = findProject(where.id);
            if (!existing) throw new Error('Project not found');
            const updated = {
                ...existing,
                ...data,
                updatedAt: new Date(),
            };
            projects.set(where.id, updated);
            return updated;
        },
    };

    pAny.brandVoiceProfile = {
        findFirst: async ({ where }: any) => {
            const bv = brandProfiles.get(where.projectId);
            if (!bv || bv.userId !== where.userId) return null;
            return bv;
        },
        create: async ({ data }: any) => {
            const row = {
                id: `bv_${brandProfiles.size + 1}`,
                ...data,
                updatedAt: new Date(),
            };
            brandProfiles.set(data.projectId, row);
            return row;
        },
        update: async ({ where, data }: any) => {
            const existing = [...brandProfiles.values()].find((b) => b.id === where.id);
            if (!existing) throw new Error('BrandVoiceProfile not found');
            const updated = {
                ...existing,
                ...data,
                updatedAt: new Date(),
            };
            brandProfiles.set(existing.projectId, updated);
            return updated;
        },
    };

    return {
        projects,
        brandProfiles,
        restore() {
            pAny.project = origProject;
            pAny.brandVoiceProfile = origBrandVoice;
            pAny.user = origUser;
            pAny.socialAccount = origSocialAccount;
        },
    };
}

test('3-step project setup: Step 1 pending -> Step 2 partial -> Step 3 completed + colors.secondary', async () => {
    const db = stubSetupFlowDb();
    try {
        await requestContext.run({ userId: 'user_setup_1' }, async () => {
            // Seed a legacy project without projectSetupCompleted flag
            db.projects.set('proj_legacy', {
                id: 'proj_legacy',
                userId: 'user_setup_1',
                name: 'Legacy Brand',
                projectType: 'social_media',
                socialSettings: { approvalRequired: false },
                deletedAt: null,
                createdAt: new Date(Date.now() - 86_400_000),
                updatedAt: new Date(Date.now() - 86_400_000),
            });

            // Step 1: Create project with Primary + Secondary colors & projectSetupCompleted = false, setupStep = 2
            const created = await SocialProjectService.createProject(
                {
                    name: 'Aurora Skin',
                    brandProfile: {
                        metadata: {
                            colors: { primary: '#4F46E5', secondary: '#06B6D4' },
                        },
                    },
                    settings: {
                        approvalRequired: false,
                        defaultTimezone: 'Asia/Kolkata',
                        projectSetupCompleted: false,
                        setupStep: 2,
                    },
                },
                'user_setup_1',
                'user_setup_1'
            );

            assert.equal(created.setupCompleted, false);
            assert.equal(created.setupStep, 2);

            const brandAfterStep1 = await getProjectBrandConsciousness(created.id, 'user_setup_1');
            assert.equal(brandAfterStep1.colors.primary, '#4F46E5');
            assert.equal(brandAfterStep1.colors.secondary, '#06B6D4');

            // Legacy project remains unaffected (setupCompleted === true)
            const listed = await SocialProjectService.listProjects({ userId: 'user_setup_1' });
            const legacyListed = listed.projects.find((p: any) => p.id === 'proj_legacy');
            const newListed = listed.projects.find((p: any) => p.id === created.id);
            assert.equal(legacyListed.setupCompleted, true);
            assert.equal(newListed.setupCompleted, false);
            assert.equal(newListed.setupStep, 2);

            // Step 2: Partial save with Industry, Positioning, Tone & setupStep = 3 (still uncompleted)
            await BrandVoiceService.upsertBrandVoice(created.id, {
                tone: 'Bold & energetic, Founder-led & candid',
                industry: 'Skincare & Beauty',
                positioning:
                    'We help busy urban professionals build a 2-minute dermatologist-tested skincare ritual using clean botanical actives.',
                setupStep: 3,
                metadata: {
                    projectSetupCompleted: false,
                    setupStep: 3,
                    industry: 'Skincare & Beauty',
                    mission:
                        'We help busy urban professionals build a 2-minute dermatologist-tested skincare ritual using clean botanical actives.',
                    contentLanguages: { video: 'hi', carousel: 'en', textPost: 'en' },
                },
            });

            const midProject = await SocialProjectService.getProjectById(created.id, 'user_setup_1');
            assert.equal(midProject.setupCompleted, false);
            assert.equal(midProject.setupStep, 3);

            // Step 3: Complete Goals, Target Audience, Pillars & 10-100 char Restricted Words -> completeSetup = true
            await BrandVoiceService.upsertBrandVoice(created.id, {
                tone: 'Bold & energetic, Founder-led & candid',
                targetAudience:
                    'Working professionals aged 25-38 in metro cities who want clean effective skincare without confusing 10-step routines or fake marketing claims.',
                forbiddenWords: ['No overnight miracle skin claims or fake discount urgency'],
                objectives: { primary: 'Direct Sales & Conversions' },
                completeSetup: true,
                setupStep: 3,
                metadata: {
                    projectSetupCompleted: true,
                    setupStep: 3,
                    contentPillars: ['Behind the formulation lab', '2-minute morning routine'],
                    primaryGoal: 'Direct Sales & Conversions',
                    restrictedGuidelines: 'No overnight miracle skin claims or fake discount urgency',
                },
            });

            const completedProject = await SocialProjectService.getProjectById(created.id, 'user_setup_1');
            assert.equal(completedProject.setupCompleted, true);
            assert.equal(completedProject.setupStep, 3);

            const finalBrand = await getProjectBrandConsciousness(created.id, 'user_setup_1');
            assert.equal(finalBrand.industry, 'Skincare & Beauty');
            assert.equal(finalBrand.colors.secondary, '#06B6D4');
            assert.deepEqual(finalBrand.forbiddenWords, [
                'No overnight miracle skin claims or fake discount urgency',
            ]);
        });
    } finally {
        db.restore();
    }
});
