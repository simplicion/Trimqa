import { prisma, requestContext } from '@workspace/db';
import { SAFE_ACCOUNT_SELECT, notFound } from './tenant-scope';
import { SocialTokenVault } from './publishing/token-vault';

import {
    brandPatchFromCreateBody,
    getProjectBrandConsciousness,
    mergeBrandPatch,
    updateProjectBrandConsciousness,
    type BrandConsciousnessWithPrompt,
} from './brand-consciousness';

/** @deprecated use `BrandConsciousness` from './brand-consciousness'. Kept so existing imports compile (legacy getters included). */
export type BrandConsciousnessProfile = BrandConsciousnessWithPrompt;

export interface CreateSocialProjectDTO {
    name: string;
    description?: string;
    ownerId?: string;
    managerId?: string;
    projectManagerId?: string;
    startDate?: Date | string;
    endDate?: Date | string;
    socialServices?: string[];
    /**
     * Brand consciousness fields may be sent top-level (canonical names such as `positioning`, `colors`, `logoUrl`,
     * or the older `brandPositioning`, `brandColors`, `brandLogo`, ...), inside `brandProfile`, or as
     * `brandConsciousness{...}`. They are validated by `brandPatchFromCreateBody` (brand-consciousness.ts).
     */
    [brandField: string]: any;
    brandProfile?: {
        tone?: string;
        targetAudience?: string;
        sampleViralPosts?: string[];
        forbiddenWords?: string[];
        defaultHashtags?: string[];
        standardCtas?: string[];
        metadata?: Record<string, any>;
    };
    brandVoice?: any;
    connectedAccountIds?: string[];
    teamMemberIds?: string[];
    settings?: {
        approvalRequired?: boolean;
        defaultTimezone?: string;
        storageRetentionDays?: number;
        defaultReviewerId?: string;
    };
}

export const MAX_PROJECTS_PER_USER = 2;

export class SocialProjectLimitError extends Error {
    status = 403;
    code = 'PROJECT_LIMIT_REACHED';
    constructor(message = `You can create a maximum of ${MAX_PROJECTS_PER_USER} projects per account.`) {
        super(message);
        this.name = 'SocialProjectLimitError';
    }
}

const userProjectCreateLocks = new Map<string, Promise<unknown>>();
async function withUserProjectLock<T>(userId: string, fn: () => Promise<T>): Promise<T> {
    const key = String(userId).trim();
    const prev = userProjectCreateLocks.get(key) ?? Promise.resolve();
    const run = prev.catch(() => undefined).then(fn);
    const tracked = run.catch(() => undefined).finally(() => {
        if (userProjectCreateLocks.get(key) === tracked) {
            userProjectCreateLocks.delete(key);
        }
    });
    userProjectCreateLocks.set(key, tracked);
    return run;
}

export class SocialProjectService {
    /**
     * Lists all social media projects with eager loaded real-time metrics
     */
    static async listProjects(filters?: { search?: string; status?: string; limit?: number; offset?: number; userId?: string }) {
        const userId = filters?.userId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const where: any = {
            userId,
            projectType: 'social_media',
            deletedAt: null
        };

        if (filters?.status && filters.status !== 'all') {
            where.status = filters.status;
        }

        if (filters?.search) {
            where.OR = [
                { name: { contains: filters.search, mode: 'insensitive' } },
                { description: { contains: filters.search, mode: 'insensitive' } }
            ];
        }

        const limit = filters?.limit || 50;
        const offset = filters?.offset || 0;

        const [projects, total] = await Promise.all([
            (prisma as any).project.findMany({
                where,
                take: limit,
                skip: offset,
                orderBy: { updatedAt: 'desc' },
                include: {
                    socialAccounts: {
                        select: {
                            id: true,
                            platform: true,
                            accountName: true,
                            username: true,
                            profileImageUrl: true,
                            reauthRequired: true,
                            capabilities: true
                        }
                    },
                    brandVoiceProfile: true,
                    socialPosts: {
                        select: {
                            id: true,
                            status: true,
                            scheduledFor: true,
                            createdAt: true
                        }
                    }
                }
            }),
            (prisma as any).project.count({ where })
        ]);

        const now = new Date();
        const startOfWeek = new Date(now);
        startOfWeek.setDate(now.getDate() - now.getDay());
        const endOfWeek = new Date(startOfWeek);
        endOfWeek.setDate(startOfWeek.getDate() + 7);

        const enriched = projects.map((p: any) => {
            const posts = p.socialPosts || [];

            const scheduledCount = posts.filter((post: any) => 
                post.status === 'scheduled' || (post.scheduledFor && new Date(post.scheduledFor) >= now)
            ).length;

            const publishedCount = posts.filter((post: any) => post.status === 'published').length;

            return {
                id: p.id,
                name: p.name,
                description: p.description,
                status: p.status,
                priority: p.priority,
                startDate: p.startDate,
                deadline: p.deadline,
                ownerId: p.ownerId,
                socialServices: p.socialServices || ['content_calendar', 'publishing', 'analytics'],
                socialSettings: p.socialSettings || {},
                socialAccounts: p.socialAccounts || [],
                brandVoiceProfile: p.brandVoiceProfile,
                metrics: {
                    scheduledPosts: scheduledCount,
                    publishedPosts: publishedCount,
                    totalPosts: posts.length
                },
                createdAt: p.createdAt,
                updatedAt: p.updatedAt
            };
        });

        return { projects: enriched, total };
    }

    static async getProjectById(projectId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const project = await (prisma as any).project.findFirst({
            where: { id: projectId, userId },
            include: {
                socialAccounts: { select: SAFE_ACCOUNT_SELECT },
                brandVoiceProfile: true,
                contentCalendars: {
                    include: {
                        calendarContentPieces: {
                            take: 100,
                            orderBy: { dateScheduled: 'asc' }
                        }
                    }
                },
                socialPosts: {
                    take: 100,
                    orderBy: { scheduledFor: 'asc' },
                    include: {
                        variants: true
                    }
                },
                socialConversations: {
                    take: 50,
                    orderBy: { lastMessageAt: 'desc' }
                }
            }
        });

        if (!project || project.userId !== userId || project.projectType !== 'social_media') {
            throw new Error('Project not found');
        }

        return {
            ...project,
            contentCalendars_ProjectContentCalendars: project.contentCalendars || [],
        };
    }

    static async createProject(data: CreateSocialProjectDTO, callerUserId?: string, explicitUserId?: string) {
        const userId = explicitUserId || callerUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        if (!data?.name || typeof data.name !== 'string' || !data.name.trim()) throw new Error('Project name is required');
        const brand = brandPatchFromCreateBody(data);

        const project = await withUserProjectLock(userId, async () => {
            const projModel = (prisma as any).project;
            if (typeof projModel?.count === 'function') {
                const existingCount = await projModel.count({
                    where: { userId, deletedAt: null },
                });
                if (existingCount >= MAX_PROJECTS_PER_USER) {
                    throw new SocialProjectLimitError();
                }
            }

            return projModel.create({
                data: {
                    userId,
                    name: data.name,
                    description: data.description || '',
                    status: 'in_progress',
                    priority: 'medium',
                    projectType: 'social_media',
                    startDate: data.startDate ? new Date(data.startDate) : new Date(),
                    deadline: data.endDate ? new Date(data.endDate) : null,
                    ownerId: userId || null,
                    socialServices: ['content_calendar', 'short_form_video', 'publishing'],
                    socialSettings: {
                        ...(data.settings || {}),
                        approvalRequired: false
                    }
                }
            });
        });

        const { columns, metadata } = mergeBrandPatch(project, null, brand.patch, brand.extraMetadata);
        await (prisma as any).brandVoiceProfile.create({
            data: { userId, projectId: project.id, ...columns, metadata }
        });

        if (data.connectedAccountIds && data.connectedAccountIds.length > 0) {
            await (prisma as any).socialAccount.updateMany({
                where: {
                    id: { in: data.connectedAccountIds },
                    userId
                },
                data: {
                    projectId: project.id,
                }
            });
        }

        return this.getProjectById(project.id, userId);
    }

    static async getProjectDashboardMetrics(projectId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const now = new Date();
        const startOfWeek = new Date(now);
        startOfWeek.setDate(now.getDate() - now.getDay());
        startOfWeek.setHours(0, 0, 0, 0);

        const endOfWeek = new Date(startOfWeek);
        endOfWeek.setDate(startOfWeek.getDate() + 7);
        endOfWeek.setHours(23, 59, 59, 999);

        const startOfMonth = new Date(now.getFullYear(), now.getMonth(), 1);

        const [
            project,
            postsScheduledThisWeek,
            postsPublishedThisMonth,
            postsDraftCount,
            publishingFailures,
            unreadInboxCount,
            upcomingPosts
        ] = await Promise.all([
            (prisma as any).project.findFirst({
                where: { id: projectId, userId },
                select: { id: true, name: true, status: true, projectType: true, socialSettings: true }
            }),
            (prisma as any).socialPost.count({
                where: {
                    userId,
                    projectId,
                    scheduledFor: { gte: startOfWeek, lte: endOfWeek },
                    status: { in: ['scheduled', 'approved'] }
                }
            }),
            (prisma as any).socialPost.count({
                where: {
                    userId,
                    projectId,
                    status: 'published',
                    publishedAt: { gte: startOfMonth }
                }
            }),
            (prisma as any).socialPost.count({
                where: {
                    userId,
                    projectId,
                    status: 'draft'
                }
            }),
            (prisma as any).socialPost.count({
                where: {
                    userId,
                    projectId,
                    status: 'failed'
                }
            }),
            (prisma as any).socialConversation.count({
                where: {
                    userId,
                    projectId,
                    isRead: false,
                    NOT: [
                        { platformThreadId: { startsWith: 'comment:' } },
                        { platformThreadId: { startsWith: 'tag:' } },
                    ],
                }
            }),
            (prisma as any).socialPost.findMany({
                where: {
                    userId,
                    projectId,
                    scheduledFor: { gte: now }
                },
                orderBy: { scheduledFor: 'asc' },
                take: 6,
                include: {
                    variants: true,
                    socialAccount: { select: { platform: true, accountName: true } }
                }
            })
        ]);

        if (!project || project.projectType !== 'social_media') throw new Error('Project not found');

        const attentionItems: Array<{
            id: string;
            type: 'publishing_failed' | 'overdue_task' | 'unread_inbox' | 'reauth_needed';
            title: string;
            description: string;
            priority: 'high' | 'medium' | 'critical';
            actionLink: string;
        }> = [];

        if (publishingFailures > 0) {
            attentionItems.push({
                id: 'pub-fail',
                type: 'publishing_failed',
                title: `${publishingFailures} Publishing Failure${publishingFailures > 1 ? 's' : ''}`,
                description: 'One or more platform publications failed and require retry.',
                priority: 'critical',
                actionLink: `/social-projects/${projectId}?tab=publishing`
            });
        }

        if (unreadInboxCount > 0) {
            attentionItems.push({
                id: 'unread-convs',
                type: 'unread_inbox',
                title: `${unreadInboxCount} Unread Inquiries`,
                description: '',
                priority: 'medium',
                actionLink: `/social-projects/${projectId}?tab=inbox`
            });
        }

        return {
            projectId,
            metrics: {
                postsScheduledThisWeek,
                postsAwaitingApproval: 0,
                editingTasksInProgress: 0,
                overdueTasks: 0,
                postsPublishedThisMonth,
                postsDraftCount,
                publishingFailures,
                unreadInboxCount
            },
            attentionItems,
            upcomingContent: upcomingPosts
        };
    }

    static async getProjectActivityFeed(projectId: string, limit: number = 25, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const project = await (prisma as any).project.findUnique({
            where: { id: projectId },
            select: { id: true, userId: true, projectType: true }
        });
        if (!project || project.userId !== userId || project.projectType !== 'social_media') {
            throw new Error('Project not found');
        }

        const posts = await (prisma as any).socialPost.findMany({
            where: { userId, projectId },
            take: limit,
            orderBy: { updatedAt: 'desc' },
            select: { id: true, title: true, status: true, versionNumber: true, updatedAt: true, createdAt: true }
        });

        const events: any[] = [];

        posts.forEach((p: any) => {
            const rawStatus = String(p.status || 'draft');
            const cleanStatus = rawStatus.replace(/_/g, ' ');
            const label = cleanStatus.charAt(0).toUpperCase() + cleanStatus.slice(1);
            events.push({
                id: `post-${p.id}-${p.updatedAt.getTime()}`,
                type: 'post',
                targetId: p.id,
                status: rawStatus,
                route: `/posts/${p.id}`,
                title: p.title || 'Untitled Post',
                action: rawStatus === 'published'
                    ? 'published'
                    : rawStatus === 'scheduled'
                      ? 'scheduled'
                      : rawStatus === 'failed'
                        ? 'failed'
                        : 'updated',
                description: `${label} · v${p.versionNumber || 1}`,
                timestamp: p.updatedAt,
            });
        });

        // Include recent AI 2D renders, content calendars, and shared links when models are available
        try {
            if ((prisma as any).videoRenderJob?.findMany) {
                const jobs = await (prisma as any).videoRenderJob.findMany({
                    where: { userId, projectId },
                    take: Math.min(limit, 10),
                    orderBy: { updatedAt: 'desc' },
                    select: { id: true, prompt: true, status: true, provider: true, updatedAt: true },
                });
                for (const j of jobs || []) {
                    const st = String(j.status || '').toUpperCase();
                    events.push({
                        id: `video-${j.id}-${new Date(j.updatedAt).getTime()}`,
                        type: 'video',
                        targetId: j.id,
                        status: st.toLowerCase(),
                        route: '/studio',
                        title: String(j.prompt || 'AI 2D Video').slice(0, 60),
                        action: st === 'COMPLETED' ? 'published' : st === 'FAILED' ? 'failed' : 'updated',
                        description: st === 'COMPLETED' ? '2D video ready' : st === 'FAILED' ? 'Render paused' : 'Rendering in 2D Studio',
                        timestamp: j.updatedAt,
                    });
                }
            }
        } catch {
            // Mock DBs without videoRenderJob table skip safely
        }

        try {
            if ((prisma as any).contentCalendar?.findMany) {
                const cals = await (prisma as any).contentCalendar.findMany({
                    where: { userId, projectId },
                    take: Math.min(limit, 8),
                    orderBy: { updatedAt: 'desc' },
                    select: { id: true, name: true, status: true, updatedAt: true },
                });
                for (const c of cals || []) {
                    const st = String(c.status || 'active').toLowerCase();
                    events.push({
                        id: `cal-${c.id}-${new Date(c.updatedAt).getTime()}`,
                        type: 'calendar',
                        targetId: c.id,
                        status: st,
                        route: `/planner/${c.id}`,
                        title: c.name || 'Content Calendar',
                        action: 'updated',
                        description: `Calendar · ${st}`,
                        timestamp: c.updatedAt,
                    });
                }
            }
        } catch {
            // Mock DBs without contentCalendar table skip safely
        }

        try {
            if ((prisma as any).sharedContentItem?.findMany) {
                const shared = await (prisma as any).sharedContentItem.findMany({
                    where: { userId, projectId },
                    take: Math.min(limit, 8),
                    orderBy: { updatedAt: 'desc' },
                    select: { id: true, title: true, sourcePlatform: true, status: true, updatedAt: true },
                });
                for (const s of shared || []) {
                    const st = String(s.status || 'ready').toLowerCase();
                    events.push({
                        id: `shared-${s.id}-${new Date(s.updatedAt).getTime()}`,
                        type: 'shared',
                        targetId: s.id,
                        status: st,
                        route: `/projects/${projectId}/shared_content`,
                        title: s.title || 'Shared Content',
                        action: 'updated',
                        description: `Shared ${String(s.sourcePlatform || 'link')}`,
                        timestamp: s.updatedAt,
                    });
                }
            }
        } catch {
            // Mock DBs without sharedContentItem table skip safely
        }

        events.sort((a, b) => new Date(b.timestamp).getTime() - new Date(a.timestamp).getTime());
        return events.slice(0, limit);
    }

    static async updateProjectSettings(projectId: string, payload: any, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const existing = await (prisma as any).project.findUnique({ where: { id: projectId } });
        if (!existing || existing.userId !== userId || existing.projectType !== 'social_media') throw new Error('Project not found');

        const nextName = typeof payload.name === 'string' && payload.name.trim() ? payload.name.trim() : existing.name;
        const updated = await (prisma as any).project.update({
            where: { id: projectId },
            data: {
                name: nextName,
            }
        });

        return updated;
    }

    static async linkSocialAccount(projectId: string, accountId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        await this.assertOwnedSocialProject(projectId, userId);
        await this.assertOwnedAccount(accountId, userId);
        return (prisma as any).socialAccount.update({
            where: { id: accountId, userId },
            data: { projectId },
            select: SAFE_ACCOUNT_SELECT
        });
    }

    static async unlinkSocialAccount(projectId: string, accountId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        await this.assertOwnedSocialProject(projectId, userId);
        await this.assertOwnedAccount(accountId, userId);
        return (prisma as any).socialAccount.update({
            where: { id: accountId, userId },
            data: { projectId: null },
            select: SAFE_ACCOUNT_SELECT
        });
    }

    private static async assertOwnedSocialProject(projectId: string, userId: string) {
        const project = await (prisma as any).project.findFirst({ where: { id: projectId, userId, projectType: 'social_media', deletedAt: null }, select: { id: true } });
        if (!project) throw notFound('Project');
    }

    private static async assertOwnedAccount(accountId: string, userId: string) {
        const account = await (prisma as any).socialAccount.findFirst({ where: { id: accountId, userId }, select: { id: true } });
        if (!account) throw notFound('Social account');
    }

    static async deleteProject(projectId: string, explicitUserId?: string) {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('Authentication required');

        const existing = await (prisma as any).project.findUnique({ where: { id: projectId } });
        if (!existing || existing.userId !== userId || existing.projectType !== 'social_media') {
            throw new Error('Project not found');
        }

        const accounts = await (prisma as any).socialAccount.findMany({
            where: { projectId, userId },
            select: { id: true }
        });

        for (const acc of accounts) {
            try {
                await SocialTokenVault.revoke(acc.id);
            } catch (_) {}
        }

        if (accounts.length > 0) {
            await (prisma as any).socialAccount.deleteMany({
                where: { projectId, userId }
            });
        }

        const updated = await (prisma as any).project.update({
            where: { id: projectId },
            data: { deletedAt: new Date() }
        });

        return updated;
    }

    static async getProjectBrandConsciousness(projectId: string, explicitUserId?: string): Promise<BrandConsciousnessWithPrompt> {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        return getProjectBrandConsciousness(projectId, userId);
    }

    static async updateBrandConsciousness(projectId: string, payload: unknown, explicitUserId?: string): Promise<BrandConsciousnessWithPrompt> {
        const userId = explicitUserId || (requestContext.getStore()?.userId as string);
        return updateProjectBrandConsciousness(projectId, userId, payload);
    }
}
