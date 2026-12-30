import { getDb } from '../publishing/http';
import { CreateEngagementRuleDTO, UpdateEngagementRuleDTO } from './types';
import { SAFE_ACCOUNT_SELECT, SocialDomainError, assertOwnedProjectId, assertSameProject, notFound, requireUserId } from '../tenant-scope';
import { buildPlatformProfileUrl, decodeLeadNotes } from './lead-scanner.service';

const invalid = (message: string) => new SocialDomainError('VALIDATION_FAILED', 400, message);

const TRIGGERS = ['comment_keyword', 'comment_any', 'dm_inbound', 'mention'];
const MODES = ['contains', 'exact', 'regex'];

/** Rejects catastrophic-backtracking regex shapes (nested quantifiers, quantified alternations, excessive wildcards). */
export function isUnsafeRegexPattern(pattern: string): boolean {
    if (!pattern || pattern.length > 200) return true;
    // Detect nested quantifiers like (a+)+, (.*a)*, (\w+)+, (a|aa)+, (.+){2,}
    if (/(\((?:[^()\\]|\\.)*[+*?]\s*(?:[^()\\]|\\.)*\)|\[(?:[^\]\\]|\\.)+\])[+*{]/.test(pattern)) return true;
    if (/\([^)]*\|[^)]*\)[+*{]/.test(pattern)) return true;
    if (/(\.\*|\.\+).*(\.\*|\.\+)/.test(pattern)) return true;
    if (/\\[1-9]/.test(pattern)) return true; // backreferences cause exponential backtracking
    return false;
}

/** Shape checks shared by create/update: enums, keyword limits, safe regex compilation, https deliverable. */
function validateRuleShape(dto: Partial<CreateEngagementRuleDTO> & { status?: string }) {
    if (dto.status !== undefined && !['active', 'paused', 'archived'].includes(dto.status)) throw invalid('status must be active, paused or archived');
    if (dto.triggerType !== undefined && !TRIGGERS.includes(dto.triggerType)) throw invalid(`triggerType must be one of ${TRIGGERS.join(', ')}`);
    if (dto.matchMode !== undefined && !MODES.includes(dto.matchMode)) throw invalid(`matchMode must be one of ${MODES.join(', ')}`);
    if (dto.triggerKeywords !== undefined) {
        if (!Array.isArray(dto.triggerKeywords) || dto.triggerKeywords.length > 50) throw invalid('triggerKeywords must be an array of at most 50 entries');
        for (const k of dto.triggerKeywords) {
            if (typeof k !== 'string' || k.length > 200) throw invalid('each keyword must be a string of at most 200 characters');
            if (dto.matchMode === 'regex') {
                if (isUnsafeRegexPattern(k)) {
                    throw invalid(`unsafe regular expression pattern rejected (ReDoS protection): ${k}`);
                }
                try { new RegExp(k, 'i'); } catch { throw invalid(`invalid regular expression: ${k}`); }
            }
        }
    }
    if (dto.actionPublicReplies !== undefined && (!Array.isArray(dto.actionPublicReplies) || dto.actionPublicReplies.length > 20 || dto.actionPublicReplies.some((r) => typeof r !== 'string' || r.length > 1000))) {
        throw invalid('actionPublicReplies must be at most 20 strings of at most 1000 characters');
    }
    if (dto.actionAiPublicReply !== undefined && dto.actionAiPublicReply !== null && typeof dto.actionAiPublicReply !== 'boolean') {
        throw invalid('actionAiPublicReply must be a boolean or null');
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
     * A rule may only reference the caller's own project, social account and post: otherwise a user could make
     * another user's account auto-reply / DM. Ids of another user (or unknown ids) are a 404.
     */
    private static async assertReferencesOwned(userId: string, dto: { projectId?: string | null; socialAccountId?: string | null; postId?: string | null }) {
        const db = getDb();
        const targetProjectId = dto.projectId ? await assertOwnedProjectId(db, userId, String(dto.projectId)) : null;
        if (dto.socialAccountId) {
            const acc = await db.socialAccount.findFirst({
                where: { id: String(dto.socialAccountId), userId },
                select: { id: true, projectId: true },
            });
            if (!acc) throw notFound('Social account');
            if (targetProjectId && acc.projectId) {
                assertSameProject('Social account', acc.projectId, targetProjectId);
            }
        }
        if (dto.postId) {
            const post = await db.socialPost.findFirst({
                where: { id: String(dto.postId), userId },
                select: { id: true, projectId: true },
            });
            if (!post) throw notFound('Post');
            if (targetProjectId && post.projectId) {
                assertSameProject('Post', post.projectId, targetProjectId);
            }
        }
    }

    /**
     * Creates a new engagement automation rule.
     */
    static async createRule(userId: string, dto: CreateEngagementRuleDTO): Promise<any> {
        requireUserId(userId);
        if (!dto || typeof dto.name !== 'string' || !dto.name.trim()) throw invalid('name is required');
        if (!dto.triggerType) throw invalid('triggerType is required');
        if (dto.actionDmTemplate !== undefined && typeof dto.actionDmTemplate !== 'string') {
            throw invalid('actionDmTemplate must be a string');
        }
        validateRuleShape(dto);
        validateTarget(dto);
        await this.assertReferencesOwned(userId, dto);
        const db = getDb();

        const rule = await db.socialEngagementRule.create({
            data: {
                userId,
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
                actionAiPublicReply: dto.actionAiPublicReply !== undefined ? dto.actionAiPublicReply : null,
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
     * Lists rules for a user with optional filters.
     */
    static async listRules(userId: string, filters?: { projectId?: string; socialAccountId?: string; postId?: string; status?: string }): Promise<any[]> {
        const db = getDb();
        const whereClause: any = { userId };

        if (filters?.projectId) {
            await assertOwnedProjectId(db, userId, filters.projectId);
            whereClause.projectId = filters.projectId;
        }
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
            where: { userId, ruleId: { in: ruleIds } },
            select: {
                ruleId: true,
                publicReplySent: true,
                commentLiked: true,
                dmSent: true,
                followStatus: true,
                createdAt: true,
            },
        });
        const agg = new Map<string, { replies: number; likes: number; dms: number; followVerified: number; lastTriggeredAt: Date | null }>();
        for (const l of logs) {
            const cur = agg.get(l.ruleId) ?? { replies: 0, likes: 0, dms: 0, followVerified: 0, lastTriggeredAt: null };
            if (l.publicReplySent && String(l.publicReplySent).trim().length > 0) cur.replies++;
            if (l.commentLiked) cur.likes++;
            if (l.dmSent && String(l.dmSent).trim().length > 0) cur.dms++;
            if (l.followStatus === 'verified') cur.followVerified++;
            if (l.createdAt) {
                const dt = new Date(l.createdAt);
                if (!Number.isNaN(dt.getTime()) && (!cur.lastTriggeredAt || dt > cur.lastTriggeredAt)) {
                    cur.lastTriggeredAt = dt;
                }
            }
            agg.set(l.ruleId, cur);
        }

        return rules.map((r: any) => {
            const a = agg.get(r.id) ?? { replies: 0, likes: 0, dms: 0, followVerified: 0, lastTriggeredAt: null };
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
                lastTriggeredAt: a.lastTriggeredAt ? a.lastTriggeredAt.toISOString() : null,
            };
        });
    }

    /**
     * Retrieves a single rule with performance statistics and recent interaction logs.
     */
    static async getRule(userId: string, ruleId: string): Promise<any> {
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

        if (!rule || rule.userId !== userId) {
            throw notFound('Engagement rule');
        }

        const replyCount = await db.socialInteractionLog.count({
            where: { userId, ruleId, publicReplySent: { not: null } },
        });
        const followVerifiedCount = await db.socialInteractionLog.count({
            where: { userId, ruleId, followStatus: 'verified' },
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
    static async updateRule(userId: string, ruleId: string, dto: UpdateEngagementRuleDTO): Promise<any> {
        const db = getDb();
        const current = await this.getRule(userId, ruleId); // asserts ownership
        validateRuleShape(dto || {});
        // Validate the target the rule will have after this update.
        validateTarget({
            socialAccountId: dto.socialAccountId !== undefined ? dto.socialAccountId : current.socialAccountId,
            postId: dto.postId !== undefined ? dto.postId : current.postId,
            platformMediaId: dto.platformMediaId !== undefined ? dto.platformMediaId : current.platformMediaId,
        });
        await this.assertReferencesOwned(userId, dto || {});

        await db.socialEngagementRule.updateMany({
            where: { id: ruleId, userId },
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
                ...(dto.actionAiPublicReply !== undefined ? { actionAiPublicReply: dto.actionAiPublicReply } : {}),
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
        return this.getRule(userId, ruleId);
    }

    /**
     * Toggles an engagement rule between active and paused.
     */
    static async toggleRule(userId: string, ruleId: string): Promise<any> {
        const rule = await this.getRule(userId, ruleId);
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
    static async deleteRule(userId: string, ruleId: string): Promise<{ success: boolean }> {
        const db = getDb();
        await this.getRule(userId, ruleId); // asserts ownership

        await db.socialEngagementRule.delete({ where: { id: ruleId } });
        return { success: true };
    }

    /**
     * Aggregates telemetry stats across engagement rules.
     */
    static async getEngagementStats(userId: string, projectId?: string): Promise<{
        totalRules: number;
        totalAutomations: number;
        activeRules: number;
        totalTriggered: number;
        totalDmsSent: number;
        totalLiked: number;
        totalLeadsGenerated: number;
    }> {
        const db = getDb();
        const whereClause: any = { userId };
        if (projectId) {
            await assertOwnedProjectId(db, userId, projectId);
            whereClause.projectId = projectId;
        }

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
            where: { userId, ...(projectId ? { projectId } : {}) },
            select: { convertedLeadId: true, leadStage: true },
        });
        const totalLeadsGenerated = convRows.filter(
            (c: any) => c.convertedLeadId != null || ['engaged', 'qualified', 'handoff', 'converted'].includes(String(c.leadStage || '')),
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
     * Lists captured social leads from BOTH DMs (`SocialConversation`) AND scanned comments (`Lead`)
     * across Instagram, Facebook, YouTube, and LinkedIn.
     * `status`: `'leads'` (default, excludes converted), `'converted'`, or `'all'`.
     */
    static async getLeads(
        userId: string,
        filters?: {
            projectId?: string;
            search?: string;
            platform?: string;
            status?: string;
            postId?: string;
            platformMediaId?: string;
            from?: string;
            to?: string;
        },
    ): Promise<any[]> {
        requireUserId(userId);
        const db = getDb();
        const statusFilter = String(filters?.status || 'leads').toLowerCase();
        const platformFilter = filters?.platform ? String(filters.platform).toLowerCase() : undefined;
        const searchQ = filters?.search ? String(filters.search).trim().toLowerCase() : '';
        const fromMs = filters?.from ? Date.parse(String(filters.from)) : NaN;
        const toMs = filters?.to ? Date.parse(String(filters.to)) : NaN;

        const convWhere: any = { userId };
        if (filters?.projectId) {
            await assertOwnedProjectId(db, userId, filters.projectId);
            convWhere.projectId = filters.projectId;
        }
        if (platformFilter) convWhere.platform = platformFilter;

        let matchedThreadIds: Set<string> | null = null;
        if (filters?.postId || filters?.platformMediaId) {
            matchedThreadIds = new Set<string>();
            const ruleIds: string[] = [];
            const mediaIds: string[] = filters?.platformMediaId ? [filters.platformMediaId] : [];
            if (filters?.postId) {
                const rules = await db.socialEngagementRule.findMany({
                    where: { userId, postId: filters.postId },
                    select: { id: true, postId: true, platformMediaId: true },
                });
                for (const r of rules) {
                    if (r.postId != null && r.postId !== filters.postId) continue;
                    if (r.id) ruleIds.push(r.id);
                    if (r.platformMediaId && !mediaIds.includes(r.platformMediaId)) {
                        mediaIds.push(r.platformMediaId);
                    }
                }
            }
            const logOr: any[] = [];
            if (ruleIds.length > 0) logOr.push({ ruleId: { in: ruleIds } });
            if (mediaIds.length > 0) logOr.push({ platformMediaId: { in: mediaIds } });
            if (logOr.length > 0) {
                const logs = await db.socialInteractionLog.findMany({
                    where: { userId, OR: logOr },
                    select: { recipientId: true, ruleId: true, platformMediaId: true },
                });
                for (const l of logs) {
                    const ruleOk = Boolean(l.ruleId && ruleIds.includes(l.ruleId));
                    const mediaOk = Boolean(l.platformMediaId && mediaIds.includes(l.platformMediaId));
                    if ((ruleOk || mediaOk) && l.recipientId) {
                        matchedThreadIds.add(l.recipientId);
                    }
                }
            }
        }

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
                ['engaged', 'qualified', 'handoff', 'converted'].includes(String(c.leadStage || '')),
        );

        const convertedIds = leadConvs.map((c: any) => c.convertedLeadId).filter(Boolean);
        const crmLeads =
            convertedIds.length > 0
                ? await db.lead.findMany({ where: { id: { in: convertedIds }, userId, deletedAt: null } })
                : [];
        const crmById = new Map<string, any>(crmLeads.map((l: any) => [l.id, l]));
        const seenLeadIds = new Set<string>(convertedIds);

        // Also include comment-discovered leads stored directly in the Lead table (strictly project-scoped).
        const commentLeads = await db.lead.findMany({
            where: {
                userId,
                deletedAt: null,
                source: { startsWith: 'social_comment:' },
                ...(filters?.projectId ? { projectId: filters.projectId } : {}),
            },
            orderBy: { createdAt: 'desc' },
            take: 300,
        });

        const matchesStatus = (isConverted: boolean) => {
            if (statusFilter === 'all') return true;
            if (statusFilter === 'converted') return isConverted;
            return !isConverted;
        };

        const out: any[] = [];
        for (const conv of leadConvs) {
            if (matchedThreadIds && !matchedThreadIds.has(conv.platformThreadId)) continue;
            const crm = conv.convertedLeadId ? crmById.get(conv.convertedLeadId) : null;
            const isConverted = String(conv.leadStage || '').toLowerCase() === 'converted' || String(crm?.status || '').toLowerCase() === 'converted';
            if (!matchesStatus(isConverted)) continue;

            const qual = (conv.leadQualification as any) || {};
            const capturedAt = conv.leadQualifiedAt || conv.lastMessageAt || conv.createdAt;
            const capturedMs = capturedAt ? new Date(capturedAt).getTime() : 0;
            if (Number.isFinite(fromMs) && capturedMs < fromMs) continue;
            if (Number.isFinite(toMs) && capturedMs > toMs + 86_400_000) continue;

            const email = crm?.email || qual.email || null;
            const phone = crm?.phone || qual.phone || null;
            const notes = crm?.notes || qual.reason || null;
            const need = qual.need || null;
            const handle = conv.participantHandle || '';
            const name = crm?.name || conv.participantName || (handle ? `@${handle}` : 'Lead');

            if (searchQ) {
                const haystack = [name, handle, email, phone, need, notes, conv.lastMessageSnippet, conv.platform]
                    .filter(Boolean)
                    .join(' ')
                    .toLowerCase();
                if (!haystack.includes(searchQ)) continue;
            }

            out.push({
                id: conv.id,
                leadId: crm?.id || null,
                conversationId: conv.id,
                projectId: conv.projectId || null,
                platform: conv.platform,
                sourceKind: 'dm',
                sourcePostTitle: null,
                sourcePostUrl: null,
                name,
                handle,
                profileUrl: buildPlatformProfileUrl(conv.platform, handle, qual.profileUrl || null),
                avatarUrl: conv.participantAvatar || null,
                email,
                phone,
                need,
                budget: qual.budget || null,
                timeline: qual.timeline || null,
                notes,
                leadScore: conv.leadScore ?? crm?.leadScore ?? null,
                leadStage: isConverted ? 'converted' : (conv.leadStage || crm?.status || 'qualified'),
                isConverted,
                lastMessageSnippet: conv.lastMessageSnippet || null,
                capturedAt: capturedAt ? new Date(capturedAt).toISOString() : null,
            });
        }

        for (const lead of commentLeads) {
            if (seenLeadIds.has(lead.id)) continue;
            const { meta, plainNotes } = decodeLeadNotes(lead.notes);
            if (matchedThreadIds) {
                const postMatch = Boolean(filters?.postId && meta?.sourcePostId === filters.postId);
                const threadMatch = Boolean(meta?.recipientId && matchedThreadIds.has(meta.recipientId));
                if (!postMatch && !threadMatch) continue;
            }
            if (filters?.projectId && meta?.projectId && meta.projectId !== filters.projectId) continue;
            const plat = String(meta?.platform || String(lead.source || '').split(':')[1] || '').toLowerCase();
            if (platformFilter && plat !== platformFilter) continue;

            const isConverted = String(lead.status || '').toLowerCase() === 'converted';
            if (!matchesStatus(isConverted)) continue;

            const capturedAt = lead.updatedAt || lead.createdAt;
            const capturedMs = capturedAt ? new Date(capturedAt).getTime() : 0;
            if (Number.isFinite(fromMs) && capturedMs < fromMs) continue;
            if (Number.isFinite(toMs) && capturedMs > toMs + 86_400_000) continue;

            const handle = meta?.handle || '';
            if (searchQ) {
                const haystack = [lead.name, handle, lead.email, lead.phone, plainNotes, meta?.snippet, meta?.sourcePostTitle, plat]
                    .filter(Boolean)
                    .join(' ')
                    .toLowerCase();
                if (!haystack.includes(searchQ)) continue;
            }

            out.push({
                id: lead.id,
                leadId: lead.id,
                conversationId: null,
                projectId: meta?.projectId || null,
                platform: plat,
                sourceKind: meta?.sourceKind || 'comment',
                sourcePostTitle: meta?.sourcePostTitle || null,
                sourcePostUrl: meta?.sourcePostUrl || null,
                name: lead.name || handle || 'Lead',
                handle,
                profileUrl: buildPlatformProfileUrl(plat, handle, meta?.profileUrl || null),
                avatarUrl: null,
                email: lead.email || null,
                phone: lead.phone || null,
                need: null,
                budget: null,
                timeline: null,
                notes: plainNotes,
                leadScore: lead.leadScore ?? null,
                leadStage: isConverted ? 'converted' : 'lead',
                isConverted,
                lastMessageSnippet: meta?.snippet || plainNotes || null,
                capturedAt: capturedAt ? new Date(capturedAt).toISOString() : null,
            });
        }

        out.sort((a, b) => Date.parse(b.capturedAt || '') - Date.parse(a.capturedAt || ''));
        return out;
    }
}
