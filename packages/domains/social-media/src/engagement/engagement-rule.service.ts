import { getDb } from '../publishing/http';
import { CreateEngagementRuleDTO, UpdateEngagementRuleDTO } from './types';
import { SAFE_ACCOUNT_SELECT, SocialDomainError, notFound, requireCompanyId } from '../tenant-scope';

const invalid = (message: string) => new SocialDomainError('VALIDATION_FAILED', 400, message);

const TRIGGERS = ['comment_keyword', 'comment_any', 'dm_inbound', 'mention'];
const MODES = ['contains', 'exact', 'regex'];

/** Shape checks shared by create/update: enums, keyword limits, regex that compiles and stays short, https deliverable. */
function validateRuleShape(dto: Partial<CreateEngagementRuleDTO> & { status?: string }) {
    if (dto.status !== undefined && !['active', 'paused', 'archived'].includes(dto.status)) throw invalid('status must be active, paused or archived');
    if (dto.triggerType !== undefined && !TRIGGERS.includes(dto.triggerType)) throw invalid(`triggerType must be one of ${TRIGGERS.join(', ')}`);
    if (dto.matchMode !== undefined && !MODES.includes(dto.matchMode)) throw invalid(`matchMode must be one of ${MODES.join(', ')}`);
    if (dto.triggerKeywords !== undefined) {
        if (!Array.isArray(dto.triggerKeywords) || dto.triggerKeywords.length > 50) throw invalid('triggerKeywords must be an array of at most 50 entries');
        for (const k of dto.triggerKeywords) {
            if (typeof k !== 'string' || k.length > 200) throw invalid('each keyword must be a string of at most 200 characters');
            if (dto.matchMode === 'regex') {
                try { new RegExp(k, 'i'); } catch { throw invalid(`invalid regular expression: ${k}`); }
            }
        }
    }
    if (dto.actionPublicReplies !== undefined && (!Array.isArray(dto.actionPublicReplies) || dto.actionPublicReplies.length > 20 || dto.actionPublicReplies.some((r) => typeof r !== 'string' || r.length > 1000))) {
        throw invalid('actionPublicReplies must be at most 20 strings of at most 1000 characters');
    }
    if (dto.actionDmTemplate !== undefined && String(dto.actionDmTemplate).length > 1000) throw invalid('actionDmTemplate is limited to 1000 characters');
    if (dto.actionDmBeforeFollowTemplate && String(dto.actionDmBeforeFollowTemplate).length > 1000) throw invalid('actionDmBeforeFollowTemplate is limited to 1000 characters');
    if (dto.actionDmAfterFollowTemplate && String(dto.actionDmAfterFollowTemplate).length > 1000) throw invalid('actionDmAfterFollowTemplate is limited to 1000 characters');
    if (dto.actionDmDeliverableUrl && !/^https:\/\/\S+$/i.test(String(dto.actionDmDeliverableUrl))) throw invalid('actionDmDeliverableUrl must be an https:// link');
    if (dto.platformMediaId != null && dto.platformMediaId !== '' && !/^[A-Za-z0-9_:.-]{1,128}$/.test(String(dto.platformMediaId))) {
        throw invalid('platformMediaId must be a platform media id');
    }
    for (const k of ['platformMediaPermalink', 'platformMediaThumbnail'] as const) {
        const v = dto[k];
        if (v != null && v !== '' && !/^https:\/\/\S{1,2000}$/i.test(String(v))) throw invalid(`${k} must be an https:// link`);
    }
    if (dto.triggerType === 'comment_keyword' && dto.triggerKeywords !== undefined && !dto.triggerKeywords.some((k) => String(k).trim())) {
        throw invalid('comment_keyword needs at least one keyword; use comment_any to reply to every comment');
    }
}

/** A media-targeted rule must name the account the media belongs to, and cannot also target an app post. */
function validateTarget(t: { socialAccountId?: string | null; postId?: string | null; platformMediaId?: string | null }) {
    if (t.platformMediaId && !t.socialAccountId) throw invalid('platformMediaId requires socialAccountId');
    if (t.platformMediaId && t.postId) throw invalid('Target either a 180 Workspace post (postId) or an existing platform post (platformMediaId), not both');
}

export class EngagementRuleService {
    /**
     * A rule may only reference the caller's own project, social account and post: otherwise a tenant could make
     * another company's account auto-reply / DM. Ids of another company (or unknown ids) are a 404.
     */
    private static async assertReferencesOwned(companyId: string, dto: { projectId?: string | null; socialAccountId?: string | null; postId?: string | null }) {
        const db = getDb();
        if (dto.projectId && !(await db.project.findFirst({ where: { id: String(dto.projectId), companyId }, select: { id: true } }))) {
            throw notFound('Project');
        }
        if (dto.socialAccountId && !(await db.socialAccount.findFirst({ where: { id: String(dto.socialAccountId), companyId }, select: { id: true } }))) {
            throw notFound('Social account');
        }
        if (dto.postId && !(await db.socialPost.findFirst({ where: { id: String(dto.postId), companyId }, select: { id: true } }))) {
            throw notFound('Post');
        }
    }

    /**
     * Creates a new engagement automation rule.
     */
    static async createRule(companyId: string, dto: CreateEngagementRuleDTO): Promise<any> {
        requireCompanyId(companyId);
        if (!dto || typeof dto.name !== 'string' || !dto.name.trim()) throw invalid('name is required');
        if (!dto.triggerType) throw invalid('triggerType is required');
        if (dto.actionDmTemplate !== undefined && typeof dto.actionDmTemplate !== 'string') {
            throw invalid('actionDmTemplate must be a string');
        }
        validateRuleShape(dto);
        validateTarget(dto);
        await this.assertReferencesOwned(companyId, dto);
        const db = getDb();

        const rule = await db.socialEngagementRule.create({
            data: {
                companyId,
                projectId: dto.projectId ?? null,
                socialAccountId: dto.socialAccountId ?? null,
                postId: dto.postId ?? null,
                platformMediaId: dto.platformMediaId || null,
                platformMediaPermalink: dto.platformMediaId ? dto.platformMediaPermalink || null : null,
                platformMediaThumbnail: dto.platformMediaId ? dto.platformMediaThumbnail || null : null,
                name: dto.name.trim(),
                status: 'active',
                triggerType: dto.triggerType,
                triggerKeywords: dto.triggerKeywords || [],
                matchMode: dto.matchMode || 'contains',
                actionAutoLike: dto.actionAutoLike ?? true,
                actionPublicReplies: dto.actionPublicReplies || [],
                actionSendDm: dto.actionSendDm ?? true,
                actionDmTemplate: (dto.actionDmTemplate ?? '').trim(),
                actionDmDeliverableUrl: dto.actionDmDeliverableUrl ?? null,
                actionDmButtons: dto.actionDmButtons ?? [],
                requireFollow: dto.requireFollow ?? false,
                actionDmBeforeFollowTemplate: dto.actionDmBeforeFollowTemplate ? dto.actionDmBeforeFollowTemplate.trim() : null,
                actionDmAfterFollowTemplate: dto.actionDmAfterFollowTemplate ? dto.actionDmAfterFollowTemplate.trim() : null,
                actionEnableAiAgent: dto.actionEnableAiAgent ?? true,
                aiAgentGoal: dto.aiAgentGoal ?? 'qualify_lead',
                aiAgentPromptOverride: dto.aiAgentPromptOverride ?? null,
            },
        });

        return rule;
    }

    /**
     * Lists rules for a company with optional filters.
     */
    static async listRules(companyId: string, filters?: { projectId?: string; socialAccountId?: string; postId?: string; status?: string }): Promise<any[]> {
        const db = getDb();
        const whereClause: any = { companyId };

        if (filters?.projectId) whereClause.projectId = filters.projectId;
        if (filters?.socialAccountId) whereClause.socialAccountId = filters.socialAccountId;
        if (filters?.postId) whereClause.postId = filters.postId;
        if (filters?.status) whereClause.status = filters.status;

        const rules = await db.socialEngagementRule.findMany({
            where: whereClause,
            orderBy: { createdAt: 'desc' },
            include: {
                socialAccount: { select: { id: true, accountName: true, username: true, platform: true } },
                socialPost: { select: { id: true, title: true, content: true } },
            },
        });

        if (!rules.length) return [];
        const ruleIds = rules.map((r: any) => r.id);
        const logs = await db.socialInteractionLog.findMany({
            where: { companyId, ruleId: { in: ruleIds } },
            select: {
                ruleId: true,
                publicReplySent: true,
                commentLiked: true,
                dmSent: true,
                followStatus: true,
            },
        });
        const agg = new Map<string, { replies: number; likes: number; dms: number; followVerified: number }>();
        for (const l of logs) {
            const cur = agg.get(l.ruleId) ?? { replies: 0, likes: 0, dms: 0, followVerified: 0 };
            if (l.publicReplySent && String(l.publicReplySent).trim().length > 0) cur.replies++;
            if (l.commentLiked) cur.likes++;
            if (l.dmSent && String(l.dmSent).trim().length > 0) cur.dms++;
            if (l.followStatus === 'verified') cur.followVerified++;
            agg.set(l.ruleId, cur);
        }

        return rules.map((r: any) => {
            const a = agg.get(r.id) ?? { replies: 0, likes: 0, dms: 0, followVerified: 0 };
            const postTitle = r.socialPost?.title?.trim()
                || (r.socialPost?.content ? String(r.socialPost.content).split(/\r?\n/)[0].slice(0, 90) : null);
            return {
                ...r,
                targetPostTitle: postTitle,
                totalTriggered: r.statsTriggeredCount ?? 0,
                totalDmsSent: Math.max(r.statsDmsSentCount ?? 0, a.dms),
                totalLiked: Math.max(r.statsCommentsLiked ?? 0, a.likes),
                totalCommentReplies: a.replies,
                totalFollowVerified: a.followVerified,
            };
        });
    }

    /**
     * Retrieves a single rule with performance statistics and recent interaction logs.
     */
    static async getRule(companyId: string, ruleId: string): Promise<any> {
        const db = getDb();
        const rule = await db.socialEngagementRule.findUnique({
            where: { id: ruleId },
            include: {
                // Never the full account row: it carries the legacy plaintext token columns.
                socialAccount: { select: SAFE_ACCOUNT_SELECT },
                socialPost: true,
                logs: {
                    orderBy: { createdAt: 'desc' },
                    take: 50,
                },
            },
        });

        if (!rule || rule.companyId !== companyId) {
            throw notFound('Engagement rule');
        }

        const replyCount = await db.socialInteractionLog.count({
            where: { companyId, ruleId, publicReplySent: { not: null } },
        });
        const followVerifiedCount = await db.socialInteractionLog.count({
            where: { companyId, ruleId, followStatus: 'verified' },
        });
        const postTitle = rule.socialPost?.title?.trim()
            || (rule.socialPost?.content ? String(rule.socialPost.content).split(/\r?\n/)[0].slice(0, 90) : null);

        return {
            ...rule,
            targetPostTitle: postTitle,
            totalTriggered: rule.statsTriggeredCount ?? 0,
            totalDmsSent: rule.statsDmsSentCount ?? 0,
            totalLiked: rule.statsCommentsLiked ?? 0,
            totalCommentReplies: replyCount,
            totalFollowVerified: followVerifiedCount,
        };
    }

    /**
     * Updates an engagement automation rule.
     */
    static async updateRule(companyId: string, ruleId: string, dto: UpdateEngagementRuleDTO): Promise<any> {
        const db = getDb();
        const current = await this.getRule(companyId, ruleId); // asserts ownership
        validateRuleShape(dto || {});
        // Validate the target the rule will have after this update.
        validateTarget({
            socialAccountId: dto.socialAccountId !== undefined ? dto.socialAccountId : current.socialAccountId,
            postId: dto.postId !== undefined ? dto.postId : current.postId,
            platformMediaId: dto.platformMediaId !== undefined ? dto.platformMediaId : current.platformMediaId,
        });
        await this.assertReferencesOwned(companyId, dto || {});

        await db.socialEngagementRule.updateMany({
            where: { id: ruleId, companyId },
            data: {
                ...(dto.projectId !== undefined ? { projectId: dto.projectId || null } : {}),
                ...(dto.socialAccountId !== undefined ? { socialAccountId: dto.socialAccountId || null } : {}),
                ...(dto.postId !== undefined ? { postId: dto.postId || null } : {}),
                ...(dto.platformMediaId !== undefined
                    ? {
                          platformMediaId: dto.platformMediaId || null,
                          platformMediaPermalink: dto.platformMediaId ? dto.platformMediaPermalink || null : null,
                          platformMediaThumbnail: dto.platformMediaId ? dto.platformMediaThumbnail || null : null,
                      }
                    : {}),
                ...(dto.name ? { name: dto.name.trim() } : {}),
                ...(dto.status ? { status: dto.status } : {}),
                ...(dto.triggerType ? { triggerType: dto.triggerType } : {}),
                ...(dto.triggerKeywords !== undefined ? { triggerKeywords: dto.triggerKeywords } : {}),
                ...(dto.matchMode ? { matchMode: dto.matchMode } : {}),
                ...(dto.actionAutoLike !== undefined ? { actionAutoLike: dto.actionAutoLike } : {}),
                ...(dto.actionPublicReplies !== undefined ? { actionPublicReplies: dto.actionPublicReplies } : {}),
                ...(dto.actionSendDm !== undefined ? { actionSendDm: dto.actionSendDm } : {}),
                ...(dto.actionDmTemplate !== undefined ? { actionDmTemplate: String(dto.actionDmTemplate).trim() } : {}),
                ...(dto.actionDmDeliverableUrl !== undefined ? { actionDmDeliverableUrl: dto.actionDmDeliverableUrl } : {}),
                ...(dto.actionDmButtons !== undefined ? { actionDmButtons: dto.actionDmButtons } : {}),
                ...(dto.requireFollow !== undefined ? { requireFollow: dto.requireFollow } : {}),
                ...(dto.actionDmBeforeFollowTemplate !== undefined ? { actionDmBeforeFollowTemplate: dto.actionDmBeforeFollowTemplate ? dto.actionDmBeforeFollowTemplate.trim() : null } : {}),
                ...(dto.actionDmAfterFollowTemplate !== undefined ? { actionDmAfterFollowTemplate: dto.actionDmAfterFollowTemplate ? dto.actionDmAfterFollowTemplate.trim() : null } : {}),
                ...(dto.actionEnableAiAgent !== undefined ? { actionEnableAiAgent: dto.actionEnableAiAgent } : {}),
                ...(dto.aiAgentGoal ? { aiAgentGoal: dto.aiAgentGoal } : {}),
                ...(dto.aiAgentPromptOverride !== undefined ? { aiAgentPromptOverride: dto.aiAgentPromptOverride } : {}),
            },
        });
        return this.getRule(companyId, ruleId);
    }

    /**
     * Toggles an engagement rule between active and paused.
     */
    static async toggleRule(companyId: string, ruleId: string): Promise<any> {
        const rule = await this.getRule(companyId, ruleId);
        const newStatus = rule.status === 'active' ? 'paused' : 'active';

        const db = getDb();
        return db.socialEngagementRule.update({
            where: { id: ruleId },
            data: { status: newStatus },
        });
    }

    /**
     * Deletes an engagement automation rule.
     */
    static async deleteRule(companyId: string, ruleId: string): Promise<{ success: boolean }> {
        const db = getDb();
        await this.getRule(companyId, ruleId); // asserts ownership

        await db.socialEngagementRule.delete({ where: { id: ruleId } });
        return { success: true };
    }

    /**
     * Aggregates telemetry stats across engagement rules.
     */
    static async getEngagementStats(companyId: string, projectId?: string): Promise<{
        totalRules: number;
        totalAutomations: number;
        activeRules: number;
        totalTriggered: number;
        totalDmsSent: number;
        totalLiked: number;
        totalLeadsGenerated: number;
    }> {
        const db = getDb();
        const whereClause: any = { companyId };
        if (projectId) whereClause.projectId = projectId;

        const rules = await db.socialEngagementRule.findMany({
            where: whereClause,
            // Schema column names (SocialEngagementRule.stats*); the response keeps the total* names.
            select: {
                status: true,
                statsTriggeredCount: true,
                statsDmsSentCount: true,
                statsCommentsLiked: true,
            },
        });

        const totalRules = rules.length;
        const activeRules = rules.filter((r: any) => r.status === 'active').length;
        const totalTriggered = rules.reduce((acc: number, r: any) => acc + (r.statsTriggeredCount || 0), 0);
        const totalDmsSent = rules.reduce((acc: number, r: any) => acc + (r.statsDmsSentCount || 0), 0);
        const totalLiked = rules.reduce((acc: number, r: any) => acc + (r.statsCommentsLiked || 0), 0);

        // Leads are conversations converted into CRM leads or qualified by the AI DM agent.
        const convRows = await db.socialConversation.findMany({
            where: { companyId, ...(projectId ? { projectId } : {}) },
            select: { convertedLeadId: true, leadStage: true },
        });
        const totalLeadsGenerated = convRows.filter(
            (c: any) => c.convertedLeadId != null || ['engaged', 'qualified', 'handoff'].includes(String(c.leadStage || '')),
        ).length;

        return {
            totalRules,
            totalAutomations: totalRules,
            activeRules,
            totalTriggered,
            totalDmsSent,
            totalLiked,
            totalLeadsGenerated,
        };
    }

    /**
     * Lists captured social leads (CRM-converted or AI-qualified conversations) with search, date range,
     * platform, and source post/reel filters.
     */
    static async getLeads(
        companyId: string,
        filters?: {
            projectId?: string;
            search?: string;
            platform?: string;
            postId?: string;
            platformMediaId?: string;
            from?: string;
            to?: string;
        },
    ): Promise<any[]> {
        requireCompanyId(companyId);
        const db = getDb();
        const convWhere: any = { companyId };
        if (filters?.projectId) convWhere.projectId = filters.projectId;
        if (filters?.platform) convWhere.platform = String(filters.platform).toLowerCase();

        const conversations = await db.socialConversation.findMany({
            where: convWhere,
            orderBy: { lastMessageAt: 'desc' },
            include: {
                socialAccount: { select: { id: true, accountName: true, username: true, platform: true } },
            },
        });

        const leadConvs = conversations.filter(
            (c: any) =>
                c.convertedLeadId != null ||
                ['engaged', 'qualified', 'handoff'].includes(String(c.leadStage || '')),
        );

        const convertedIds = leadConvs.map((c: any) => c.convertedLeadId).filter(Boolean);
        const crmLeads =
            convertedIds.length > 0
                ? await db.lead.findMany({ where: { id: { in: convertedIds }, companyId } })
                : [];
        const crmById = new Map<string, any>(crmLeads.map((l: any) => [l.id, l]));

        // Map recipientId -> interaction logs so postId / platformMediaId filters work cleanly.
        const recipientIds = leadConvs.map((c: any) => c.platformThreadId).filter(Boolean);
        const logs =
            recipientIds.length > 0
                ? await db.socialInteractionLog.findMany({
                      where: { companyId, recipientId: { in: recipientIds } },
                      orderBy: { createdAt: 'desc' },
                      take: 250,
                  })
                : [];

        const ruleIds = Array.from(new Set(logs.map((l: any) => l.ruleId).filter(Boolean)));
        const rules =
            ruleIds.length > 0
                ? await db.socialEngagementRule.findMany({
                      where: { id: { in: ruleIds }, companyId },
                      select: { id: true, name: true, postId: true, platformMediaId: true, platformMediaPermalink: true },
                  })
                : [];
        const ruleById = new Map<string, any>(rules.map((r: any) => [r.id, r]));

        const logsByRecipient = new Map<string, any[]>();
        for (const l of logs) {
            const arr = logsByRecipient.get(l.recipientId) || [];
            arr.push(l);
            logsByRecipient.set(l.recipientId, arr);
        }

        const buildProfileUrl = (platform: string, handle: string): string => {
            const clean = String(handle || '').replace(/^@/, '').trim();
            if (!clean) return '';
            switch (String(platform || '').toLowerCase()) {
                case 'instagram':
                    return `https://instagram.com/${clean}`;
                case 'facebook':
                    return `https://facebook.com/${clean}`;
                case 'linkedin':
                    return `https://linkedin.com/in/${clean}`;
                case 'youtube':
                    return `https://youtube.com/@${clean}`;
                default:
                    return `https://instagram.com/${clean}`;
            }
        };

        const searchQ = filters?.search ? String(filters.search).trim().toLowerCase() : '';
        const fromMs = filters?.from ? Date.parse(String(filters.from)) : NaN;
        const toMs = filters?.to ? Date.parse(String(filters.to)) : NaN;

        const out: any[] = [];
        for (const conv of leadConvs) {
            const crm = conv.convertedLeadId ? crmById.get(conv.convertedLeadId) : null;
            const qual = (conv.leadQualification as any) || {};
            const rLogs = logsByRecipient.get(conv.platformThreadId) || [];
            const matchingRules = rLogs.map((l) => ruleById.get(l.ruleId)).filter(Boolean);
            const firstLog = rLogs[0];
            const sourceMediaId = firstLog?.platformMediaId || matchingRules[0]?.platformMediaId || null;
            const sourcePostId = matchingRules[0]?.postId || null;

            if (filters?.platformMediaId && sourceMediaId !== filters.platformMediaId) continue;
            if (filters?.postId && sourcePostId !== filters.postId) continue;

            const capturedAt = conv.leadQualifiedAt || conv.lastMessageAt || conv.createdAt;
            const capturedMs = capturedAt ? new Date(capturedAt).getTime() : 0;
            if (Number.isFinite(fromMs) && capturedMs < fromMs) continue;
            if (Number.isFinite(toMs) && capturedMs > toMs + 86_400_000) continue;

            const email = crm?.email || qual.email || null;
            const phone = crm?.phone || qual.phone || null;
            const notes = crm?.notes || qual.reason || null;
            const need = qual.need || null;
            const handle = conv.participantHandle || 'user';
            const name = crm?.name || conv.participantName || `@${handle}`;

            if (searchQ) {
                const haystack = [
                    name,
                    handle,
                    email,
                    phone,
                    need,
                    notes,
                    conv.lastMessageSnippet,
                    conv.platform,
                ]
                    .filter(Boolean)
                    .join(' ')
                    .toLowerCase();
                if (!haystack.includes(searchQ)) continue;
            }

            out.push({
                id: crm?.id || conv.id,
                leadId: crm?.id || null,
                conversationId: conv.id,
                projectId: conv.projectId || null,
                platform: conv.platform,
                name,
                handle,
                profileUrl: buildProfileUrl(conv.platform, handle),
                avatarUrl: conv.participantAvatar || null,
                email,
                phone,
                need,
                budget: qual.budget || null,
                timeline: qual.timeline || null,
                notes,
                leadScore: conv.leadScore ?? crm?.leadScore ?? null,
                leadStage: conv.leadStage || crm?.status || 'new',
                lastMessageSnippet: conv.lastMessageSnippet || null,
                sourcePostId,
                sourceMediaId,
                sourceRuleName: matchingRules[0]?.name || null,
                capturedAt: capturedAt ? new Date(capturedAt).toISOString() : null,
            });
        }

        return out;
    }
}
