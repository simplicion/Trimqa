import { prisma, requestContext } from '@workspace/db';

export interface UpsertBrandVoiceDTO {
    tone?: string;
    targetAudience?: string;
    sampleViralPosts?: string[];
    forbiddenWords?: string[];
    defaultHashtags?: string[];
    standardCtas?: string[];
    colors?: { primary?: string; secondary?: string; accent?: string };
    industry?: string;
    positioning?: string;
    description?: string;
    objectives?: { primary?: string };
    logoUrl?: string;
    font?: string;
    captionStylePreset?: string;
    brandType?: string;
    completeSetup?: boolean;
    setupStep?: number;
    metadata?: Record<string, any>;
}

const strings = (v: unknown): string[] | undefined =>
    Array.isArray(v) ? v.filter((x) => typeof x === 'string').map((x) => x.trim()).filter(Boolean) : undefined;

/**
 * Legacy brand-voice endpoints (`GET/POST /brand-voice/:projectId`) used by the mobile app.
 * The full brand profile lives behind `/projects/:id/brand-consciousness` (brand-consciousness.ts); both read and
 * write the same BrandVoiceProfile row. Nothing here invents values: an absent profile returns empty fields.
 */
export class BrandVoiceService {
    private static async assertProject(projectId: string, userId: string) {
        const project = await (prisma as any).project.findFirst({
            where: { id: projectId, userId, projectType: 'social_media', deletedAt: null },
            select: { id: true, socialSettings: true },
        });
        if (!project) throw new Error('Project not found');
        return project;
    }

    static async getBrandVoice(projectId: string) {
        const userId = requestContext.getStore()?.userId as string;
        if (!userId) throw new Error('Authentication required');
        await this.assertProject(projectId, userId);

        const profile = await (prisma as any).brandVoiceProfile.findFirst({
            where: { userId, projectId }
        });

        if (!profile) {
            return {
                projectId,
                userId,
                tone: '',
                targetAudience: '',
                sampleViralPosts: [],
                forbiddenWords: [],
                defaultHashtags: [],
                standardCtas: [],
                metadata: {}
            };
        }

        return profile;
    }

    static async upsertBrandVoice(
        projectIdOrData: string | (UpsertBrandVoiceDTO & { projectId?: string }),
        maybeData?: UpsertBrandVoiceDTO
    ) {
        const projectId = typeof projectIdOrData === 'string' ? projectIdOrData : (projectIdOrData.projectId as string);
        const data = (typeof projectIdOrData === 'string' ? maybeData : projectIdOrData) || {};
        if (!projectId) throw new Error('Project ID required');

        const userId = requestContext.getStore()?.userId as string;
        if (!userId) throw new Error('Authentication required');
        const ownedProject = await this.assertProject(projectId, userId);

        const existing = await (prisma as any).brandVoiceProfile.findFirst({ where: { userId, projectId } });
        const oldMeta = existing?.metadata && typeof existing.metadata === 'object' && !Array.isArray(existing.metadata) ? existing.metadata : {};
        const oldBrand = oldMeta.brand && typeof oldMeta.brand === 'object' && !Array.isArray(oldMeta.brand) ? oldMeta.brand : {};
        const incomingMeta = data.metadata && typeof data.metadata === 'object' && !Array.isArray(data.metadata) ? data.metadata : {};
        const { brand: _ignored, ...safeIncoming } = incomingMeta as Record<string, any>;

        const incomingColors = data.colors && typeof data.colors === 'object' ? data.colors : {};
        const nextBrand: Record<string, any> = {
            ...oldBrand,
            ...(typeof data.industry === 'string' ? { industry: data.industry.trim() } : {}),
            ...(typeof data.positioning === 'string' ? { positioning: data.positioning.trim() } : {}),
            ...(typeof data.description === 'string' ? { description: data.description.trim() } : {}),
            ...(typeof data.logoUrl === 'string' ? { logoUrl: data.logoUrl.trim() } : {}),
            ...(typeof data.font === 'string' ? { font: data.font.trim() } : {}),
            ...(typeof data.captionStylePreset === 'string' ? { captionStylePreset: data.captionStylePreset.trim() } : {}),
            ...(typeof data.brandType === 'string' ? { brandType: data.brandType.trim() } : {}),
            ...(data.objectives && typeof data.objectives === 'object'
                ? { objectives: { ...(oldBrand.objectives || {}), ...data.objectives } }
                : {}),
            ...((Object.keys(incomingColors).length > 0 || safeIncoming.primaryColor || safeIncoming.secondaryColor || safeIncoming.accentColor)
                ? {
                      colors: {
                          ...(oldBrand.colors || {}),
                          ...(typeof incomingColors.primary === 'string' ? { primary: incomingColors.primary } : {}),
                          ...(typeof incomingColors.secondary === 'string' ? { secondary: incomingColors.secondary } : {}),
                          ...(typeof incomingColors.accent === 'string' ? { accent: incomingColors.accent } : {}),
                          ...(!incomingColors.primary && typeof safeIncoming.primaryColor === 'string'
                              ? { primary: safeIncoming.primaryColor }
                              : {}),
                          ...(!incomingColors.secondary && typeof safeIncoming.secondaryColor === 'string'
                              ? { secondary: safeIncoming.secondaryColor }
                              : {}),
                          ...(!incomingColors.accent && typeof safeIncoming.accentColor === 'string'
                              ? { accent: safeIncoming.accentColor }
                              : {}),
                      },
                  }
                : {}),
        };

        const fields = {
            ...(typeof data.tone === 'string' ? { tone: data.tone.trim() } : {}),
            ...(typeof data.targetAudience === 'string' ? { targetAudience: data.targetAudience.trim() } : {}),
            ...(strings(data.sampleViralPosts) ? { sampleViralPosts: strings(data.sampleViralPosts) } : {}),
            ...(strings(data.forbiddenWords) ? { forbiddenWords: strings(data.forbiddenWords) } : {}),
            ...(strings(data.defaultHashtags) ? { defaultHashtags: strings(data.defaultHashtags) } : {}),
            ...(strings(data.standardCtas) ? { standardCtas: strings(data.standardCtas) } : {}),
            metadata: {
                ...oldMeta,
                ...safeIncoming,
                ...(Object.keys(nextBrand).length > 0 ? { brand: nextBrand } : {}),
            },
        };

        const saved = existing
            ? await (prisma as any).brandVoiceProfile.update({ where: { id: existing.id }, data: fields })
            : await (prisma as any).brandVoiceProfile.create({
                  data: { userId, projectId, tone: '', targetAudience: '', ...fields },
              });

        const nextSetupCompleted =
            data.completeSetup === true
                ? true
                : typeof safeIncoming.projectSetupCompleted === 'boolean'
                ? safeIncoming.projectSetupCompleted
                : undefined;
        const nextSetupStep =
            data.completeSetup === true
                ? 3
                : typeof data.setupStep === 'number'
                ? data.setupStep
                : typeof safeIncoming.setupStep === 'number'
                ? safeIncoming.setupStep
                : undefined;

        if ((nextSetupCompleted !== undefined || nextSetupStep !== undefined) && typeof (prisma as any).project?.update === 'function') {
            const oldSettings =
                ownedProject?.socialSettings && typeof ownedProject.socialSettings === 'object' && !Array.isArray(ownedProject.socialSettings)
                    ? ownedProject.socialSettings
                    : {};
            await (prisma as any).project.update({
                where: { id: projectId },
                data: {
                    socialSettings: {
                        ...oldSettings,
                        ...(nextSetupCompleted !== undefined ? { projectSetupCompleted: nextSetupCompleted } : {}),
                        ...(nextSetupStep !== undefined ? { setupStep: nextSetupStep } : {}),
                    },
                },
            });
        }

        return saved;
    }
}
