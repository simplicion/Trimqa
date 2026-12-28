import { fenceUntrusted, sanitizeInlineUntrusted, UNTRUSTED_DATA_POLICY } from '@workspace/ai/agent-runs';
import { getDb } from '../publishing/http';
import { ManagerTurnResult, ManagerAction, ManagerActionType, ManagerUserIntent, DelegatedAgentType } from './types';
import { AnalyticsSubagent } from './analytics-subagent';
import { CalendarSubagent, PivotRegenerate } from './calendar-subagent';
import { InboxSubagent } from './inbox-subagent';
import { DirectorSubagent } from './director-subagent';
import { VideoIntelligenceService } from './video-intelligence.service';
import { MilestoneService } from './milestone.service';
import { loadFullWorkspaceSnapshot } from './workspace-snapshot';
import { compactConversationSummary, retrieveRelevantMemoryChunks, summarizeHistoricalPerformance } from './manager-memory-chunker';
import { requireUserId, SocialDomainError, notFound } from '../tenant-scope';
import { requireEngagementLlm, generateWithTimeout, parseLlmJson, loadBrandForReplies } from '../engagement/engagement-ai';

const INTENTS: ManagerUserIntent[] = ['analytics', 'calendar_update', 'inbox_hunt', 'director_rule', 'video_intel', 'general_query'];
const AGENTS: DelegatedAgentType[] = ['analytics', 'calendar', 'inbox', 'director', 'video_intel'];
const ACTION_TYPES: ManagerActionType[] = [
    'update_calendar',
    'open_inbox_conversation',
    'apply_director_rule',
    'analyze_video',
    'quick_reply',
    'create_milestone',
    'update_milestone',
    'delete_milestone',
    'open_calendar',
    'open_posts',
    'open_studio',
    'open_library',
    'open_engagement',
];
const MAX_MESSAGE = 4000;
const HISTORY_TURNS = 16;

type Section<T> = { ok: true; data: T } | { ok: false; unavailable: string };
const section = async <T>(p: Promise<T>): Promise<Section<T>> => {
    try {
        return { ok: true, data: await p };
    } catch (err: any) {
        return { ok: false, unavailable: String(err?.message || err).slice(0, 160) };
    }
};
const view = <T>(s: Section<T> | null) => (s == null ? 'not loaded (no project selected)' : s.ok ? s.data : `UNAVAILABLE: ${(s as { unavailable: string }).unavailable}`);

/** Keeps only well-formed actions the client can run; ids that the context did not produce are dropped. */
export function sanitizeManagerActions(raw: unknown, ctx: { projectId: string | null; conversationIds: Set<string> }): ManagerAction[] {
    if (!Array.isArray(raw)) return [];
    const out: ManagerAction[] = [];
    for (const a of raw.slice(0, 4)) {
        if (!a || typeof a !== 'object' || !ACTION_TYPES.includes((a as any).type)) continue;
        const type = (a as any).type as ManagerAction['type'];
        const label = sanitizeInlineUntrusted((a as any).label, 60);
        if (!label) continue;
        const p = (a as any).payload && typeof (a as any).payload === 'object' ? (a as any).payload : {};
        let payload: Record<string, any>;
        if (type === 'open_inbox_conversation') {
            const id = String(p.conversationId || '');
            if (!ctx.conversationIds.has(id)) continue;
            payload = { conversationId: id, deepLink: `/inbox?conversationId=${encodeURIComponent(id)}` };
        } else if (type === 'update_calendar' || type === 'apply_director_rule') {
            if (!ctx.projectId) continue;
            payload =
                type === 'update_calendar'
                    ? { projectId: ctx.projectId, fromDay: Number(p.fromDay) || undefined, format: sanitizeInlineUntrusted(p.format, 80) }
                    : { projectId: ctx.projectId, rule: sanitizeInlineUntrusted(p.rule, 300) };
            if (type === 'apply_director_rule' && !payload.rule) continue;
        } else if (type === 'create_milestone') {
            if (!ctx.projectId) continue;
            const title = sanitizeInlineUntrusted(p.title, 120);
            if (!title) continue;
            payload = {
                projectId: ctx.projectId,
                title,
                targetCount: Math.max(1, Number(p.targetCount) || 30),
                unit: sanitizeInlineUntrusted(p.unit, 32) || 'videos',
                cadence: sanitizeInlineUntrusted(p.cadence, 80) || null,
            };
        } else if (type === 'update_milestone' || type === 'delete_milestone') {
            if (!ctx.projectId) continue;
            const milestoneId = String(p.milestoneId || '').trim();
            if (!milestoneId) continue;
            payload = {
                projectId: ctx.projectId,
                milestoneId,
                ...(type === 'update_milestone' ? { completed: p.completed === true, title: sanitizeInlineUntrusted(p.title, 120) || undefined, targetCount: p.targetCount ? Number(p.targetCount) : undefined } : {}),
            };
        } else if (type === 'open_calendar') {
            if (!ctx.projectId) continue;
            const calendarId = p.calendarId ? String(p.calendarId).trim() : undefined;
            payload = { projectId: ctx.projectId, ...(calendarId ? { calendarId } : {}) };
        } else if (type === 'open_posts') {
            if (!ctx.projectId) continue;
            const filter = sanitizeInlineUntrusted(p.filter, 24) || 'pending';
            const postId = p.postId ? String(p.postId).trim() : undefined;
            payload = { projectId: ctx.projectId, filter, ...(postId ? { postId } : {}) };
        } else if (type === 'open_library') {
            if (!ctx.projectId) continue;
            const folderId = p.folderId ? String(p.folderId).trim() : undefined;
            payload = { projectId: ctx.projectId, ...(folderId ? { folderId } : {}) };
        } else if (type === 'open_studio' || type === 'open_engagement') {
            if (!ctx.projectId) continue;
            payload = { projectId: ctx.projectId };
        } else {
            payload = { text: sanitizeInlineUntrusted(p.text, 300) };
        }
        out.push({ id: `act_${out.length + 1}`, label, type, payload });
    }
    return out;
}

export class ManagerOrchestratorService {
    private static async requireProject(userId: string, projectId: string | null | undefined): Promise<string | null> {
        if (!projectId) return null;
        const p = await (getDb() as any).project.findFirst({ where: { id: String(projectId), userId }, select: { id: true } });
        if (!p) throw notFound('Project');
        return p.id;
    }

    /** Lists the caller's manager conversations (newest first). */
    static async listConversations(userId: string, projectId?: string) {
        requireUserId(userId);
        return (getDb() as any).managerConversation.findMany({
            where: { userId, ...(projectId ? { projectId } : {}) },
            orderBy: { updatedAt: 'desc' },
            take: 50,
            select: {
                id: true,
                projectId: true,
                title: true,
                summary: true,
                updatedAt: true,
                createdAt: true,
                _count: { select: { messages: true } },
            },
        });
    }

    /** Renames a conversation belonging to the caller (strictly project-scoped when projectId provided). */
    static async renameConversation(userId: string, conversationId: string, title: string, projectId?: string) {
        requireUserId(userId);
        const cleanTitle = String(title || '').replace(/\s+/g, ' ').trim().slice(0, 80);
        if (!cleanTitle) throw new SocialDomainError('VALIDATION_FAILED', 400, 'title is required');
        const db = getDb() as any;
        const conv = await db.managerConversation.findFirst({
            where: { id: String(conversationId), userId, ...(projectId ? { projectId } : {}) },
            select: { id: true },
        });
        if (!conv) throw notFound('Conversation');
        return db.managerConversation.update({
            where: { id: conv.id },
            data: { title: cleanTitle },
            select: { id: true, projectId: true, title: true, updatedAt: true },
        });
    }

    /** Deletes a conversation (and its messages) belonging to the caller. */
    static async deleteConversation(userId: string, conversationId: string, projectId?: string) {
        requireUserId(userId);
        const db = getDb() as any;
        const conv = await db.managerConversation.findFirst({
            where: { id: String(conversationId), userId, ...(projectId ? { projectId } : {}) },
            select: { id: true },
        });
        if (!conv) throw notFound('Conversation');
        await db.managerConversation.delete({ where: { id: conv.id } });
        return { deleted: true, id: conv.id };
    }

    /** Messages of one conversation, oldest first; 404 for another user's or project's conversation. */
    static async getMessages(userId: string, conversationId: string, projectId?: string) {
        requireUserId(userId);
        const db = getDb() as any;
        const conv = await db.managerConversation.findFirst({
            where: { id: String(conversationId), userId, ...(projectId ? { projectId } : {}) },
            select: { id: true },
        });
        if (!conv) throw notFound('Conversation');
        const rows = await db.managerMessage.findMany({ where: { conversationId: conv.id }, orderBy: { createdAt: 'desc' }, take: 100 });
        return rows.reverse();
    }

    /**
     * One chat turn with the 180 Manager. The answer always comes from the user's AI over real workspace data;
     * there is no canned fallback (no AI → 503 AI_NOT_CONFIGURED, slow AI → 504 AI_TIMEOUT).
     */
    static async handleUserChat(
        userId: string,
        input: { projectId?: string; conversationId?: string; message: string; attachedAssetUrl?: string },
    ): Promise<ManagerTurnResult> {
        requireUserId(userId);
        const text = String(input.message || '').trim();
        if (!text) throw new SocialDomainError('VALIDATION_FAILED', 400, 'message is required');
        if (text.length > MAX_MESSAGE) throw new SocialDomainError('VALIDATION_FAILED', 400, `message must be at most ${MAX_MESSAGE} characters`);
        const db = getDb() as any;

        const requestedProjectId = await this.requireProject(userId, input.projectId);

        // Conversation: server-owned, user-scoped, and strictly project-isolated.
        // A foreign conversation or a conversation belonging to a different project is always a 404.
        let conversation: { id: string; projectId: string | null; summary?: string | null };
        if (input.conversationId) {
            conversation = await db.managerConversation.findFirst({
                where: { id: String(input.conversationId), userId },
                select: { id: true, projectId: true, summary: true },
            });
            if (!conversation) throw notFound('Conversation');
            if (requestedProjectId && conversation.projectId !== requestedProjectId) {
                throw notFound('Conversation');
            }
        } else {
            conversation = await db.managerConversation.create({
                data: { userId, projectId: requestedProjectId, title: text.replace(/\s+/g, ' ').slice(0, 60) },
                select: { id: true, projectId: true, summary: true },
            });
        }
        const projectId = input.conversationId ? (conversation.projectId ?? null) : requestedProjectId;

        // The AI is resolved first so a missing provider fails fast, before any context is loaded.
        const llm = await requireEngagementLlm(userId);

        const ninetyDaysAgo = new Date(Date.now() - 90 * 86_400_000);
        const [analytics, calendar, inbox, director, videoIntel, brand, history, crossSessionTurns, pastSummaries, agentMemories, milestones, historicalPosts, platformSnapshot] = await Promise.all([
            projectId ? section(AnalyticsSubagent.getCrossAccountSummary(userId, projectId)) : Promise.resolve(null),
            projectId ? section(CalendarSubagent.getCalendarStatus(userId, projectId)) : Promise.resolve(null),
            projectId ? section(InboxSubagent.findOpportunities(userId, { projectId, limit: 8 })) : Promise.resolve(null),
            projectId ? section(DirectorSubagent.getDirectorPreferences(userId, projectId)) : Promise.resolve(null),
            projectId ? section(VideoIntelligenceService.getVideoIntelSummary(userId, projectId)) : Promise.resolve(null),
            projectId ? loadBrandForReplies(projectId, userId).catch(() => null) : Promise.resolve(null),
            db.managerMessage.findMany({ where: { conversationId: conversation.id }, orderBy: { createdAt: 'desc' }, take: 40 }),
            // Strict project isolation: only pull cross-chat turns from the SAME projectId (never across projects).
            projectId
                ? db.managerMessage
                      .findMany({
                          where: {
                              conversationId: { not: conversation.id },
                              conversation: { userId, projectId },
                          },
                          orderBy: { createdAt: 'desc' },
                          take: 240,
                          select: { senderType: true, content: true, createdAt: true, conversationId: true },
                      })
                      .catch(() => [])
                : Promise.resolve([]),
            // Pull rolling summaries strictly from chats inside the same projectId.
            projectId
                ? db.managerConversation
                      .findMany({
                          where: {
                              userId,
                              id: { not: conversation.id },
                              projectId,
                              summary: { not: null },
                          },
                          orderBy: { updatedAt: 'desc' },
                          take: 15,
                          select: { title: true, summary: true, updatedAt: true },
                      })
                      .catch(() => [])
                : Promise.resolve([]),
            projectId && db.agentMemory?.findMany
                ? db.agentMemory.findMany({
                      where: { userId, projectId },
                      orderBy: [{ weight: 'desc' }, { updatedAt: 'desc' }],
                      take: 20,
                      select: { kind: true, scope: true, text: true },
                  }).catch(() => [])
                : Promise.resolve([]),
            projectId ? section(MilestoneService.listMilestones(userId, projectId, { includeCompleted: true })) : Promise.resolve(null),
            projectId && db.socialPost?.findMany
                ? section(db.socialPost.findMany({
                      where: { userId, projectId, status: 'published', publishedAt: { gte: ninetyDaysAgo } },
                      orderBy: { publishedAt: 'desc' },
                      take: 60,
                      include: { variants: true, socialAccount: { select: { platform: true } } },
                  }))
                : Promise.resolve(null),
            section(loadFullWorkspaceSnapshot(db, userId, projectId)),
        ]);

        const opportunities = inbox && inbox.ok ? inbox.data : [];
        // Inbound DMs are third-party text: only ids/handles stay structured, message bodies are fenced.
        const inboxView = inbox && inbox.ok
            ? opportunities.map((o) => ({ conversationId: o.conversationId, platform: o.platform, handle: sanitizeInlineUntrusted(o.participantHandle, 60), type: o.opportunityType }))
            : view(inbox);
        const dmBodies = opportunities.map((o) => fenceUntrusted('comment', o.lastMessage, { label: `dm ${o.conversationId}`, maxChars: 500 }).block).join('\n');

        const chronologicalHistory = [...history].reverse();
        const recentHistory = chronologicalHistory.slice(-HISTORY_TURNS);
        const transcript = recentHistory
            .map((m: any) => `${m.senderType === 'user' ? 'USER' : 'MANAGER'}: ${String(m.content || '').slice(0, 800)}`)
            .join('\n');

        const combinedMemoryPool = [...crossSessionTurns].reverse();
        const relevantMemoryChunks = retrieveRelevantMemoryChunks(combinedMemoryPool, text, { recentCount: 0, maxChars: 2400 });
        const pastSessionDigest = (pastSummaries || [])
            .map((s: any) => `[${new Date(s.updatedAt).toISOString().slice(0, 10)} · ${String(s.title || 'Chat').slice(0, 48)}] ${String(s.summary || '').replace(/\s+/g, ' ').slice(0, 260)}`)
            .join('\n')
            .slice(0, 2200);
        const durableMemoryText = (agentMemories || [])
            .map((m: any) => `- (${m.kind}/${m.scope}) ${String(m.text || '').slice(0, 180)}`)
            .join('\n')
            .slice(0, 1600);
        const topVideos = historicalPosts && historicalPosts.ok ? summarizeHistoricalPerformance(historicalPosts.data, 10) : [];

        const prompt = `You are Trimqa Manager, the user's direct, humanized AI social studio operator inside Trimqa.
${UNTRUSTED_DATA_POLICY}

OUTPUT STYLE (STRICT):
- Be crisp, direct, human, and on-point. Start immediately with the exact answer and concrete facts/numbers.
- NO long stories, NO filler intros ("Sure!", "Let's check", "Here is a breakdown"), NO padding or fluff.
- Use tight **bold** labels and short bullet lines when listing multiple items. Keep replies compact to save tokens unless the user explicitly asks for full detail.
- Do NOT use emojis anywhere.

DATA VISIBILITY & ACCURACY:
- Answer ONLY from WORKSPACE DATA and PLATFORM_STATE below. Never invent numbers, accounts, trends, deals, or results.
- Never hide available platform data: show exact counts, statuses, pending/scheduled/failed posts, 2D video renders, CLI agents, carousels, library usage, automations, leads, calendars, and milestones (both active and completed) whenever relevant.
- Quote "metrics.source" (live vs stored) when citing channel analytics numbers. If an account has 0 posts or failed items, state the exact counts/errors.
- To modify calendars or editing rules, emit an action the user confirms. To navigate directly to Pending Posts, Studio, Library, Calendar, or Engagement, emit crisp short actions (2-3 word labels like "Pending Posts", "Open Studio", "Open Calendar").

MILESTONES:
- You can create, update, or delete milestones immediately via 'milestoneCommand' when asked explicitly.
- Whenever the user mentions a potential goal, posting target, cadence, subscriber/view target, or habit that is not yet tracked as a milestone, briefly ask at the end ("Want me to track this as a milestone?") AND include a "create_milestone" button in suggestedActions with clean title, targetCount, unit, and cadence.

WORKSPACE DATA (${new Date().toISOString().slice(0, 10)}):
BRAND: ${brand?.context ? brand.context.slice(0, 1200) : 'not loaded'}
ANALYTICS: ${JSON.stringify(view(analytics))}
ALL_MILESTONES: ${JSON.stringify(view(milestones))}
PLATFORM_STATE: ${JSON.stringify(view(platformSnapshot))}
HISTORICAL_TOP_VIDEOS_90D: ${JSON.stringify(topVideos)}
VIDEO_INTEL_AND_POSTS: ${JSON.stringify(view(videoIntel))}
CALENDAR_POSTS_THIS_MONTH: ${JSON.stringify(view(calendar))}
INBOX: ${JSON.stringify(inboxView)}
${dmBodies}
DIRECTOR_PREFERENCES: ${JSON.stringify(view(director))}
${durableMemoryText ? `PERSISTENT_PROJECT_MEMORY:\n${durableMemoryText}\n` : ''}${pastSessionDigest ? `PRIOR_CHAT_SUMMARIES:\n${pastSessionDigest}\n` : ''}${conversation.summary ? `CONVERSATION_SUMMARY:\n${conversation.summary}\n` : ''}${relevantMemoryChunks ? `RELEVANT_PAST_MEMORY:\n${relevantMemoryChunks}\n` : ''}
CONVERSATION SO FAR:
${transcript || '(new conversation)'}

${fenceUntrusted('other', text, { label: 'user message', maxChars: MAX_MESSAGE }).block}

Return ONLY JSON:
{"reply":"crisp direct markdown answer","intent":"${INTENTS.join('|')}","delegatedAgents":[${AGENTS.map((a) => `"${a}"`).join(',')}],
 "milestoneCommand":null | {"op":"create"|"update"|"delete","milestoneId":"optional","title":"...","targetCount":30,"unit":"videos","cadence":"1 video per day","completed":false},
 "suggestedActions":[{"label":"short 2-3 word label","type":"${ACTION_TYPES.join('|')}","payload":{}}]}
Payloads: open_inbox_conversation {"conversationId"}, open_posts {"filter":"pending|scheduled|failed|all","postId":"optional"}, open_calendar {"calendarId":"optional"}, open_studio {}, open_library {"folderId":"optional"}, open_engagement {}, update_calendar {"fromDay","format"}, apply_director_rule {"rule"}, create_milestone {"title","targetCount","unit","cadence"}, update_milestone {"milestoneId","completed"}, delete_milestone {"milestoneId"}.`;

        const parsed = parseLlmJson(await generateWithTimeout(llm, prompt, 750));
        if (!parsed || typeof parsed.reply !== 'string' || !parsed.reply.trim()) {
            throw new SocialDomainError('AI_INVALID_OUTPUT', 502, 'The AI returned an unreadable answer. Try again.');
        }
        let reply = parsed.reply.trim().slice(0, 8000);
        const intent: ManagerUserIntent = INTENTS.includes(parsed.intent) ? parsed.intent : 'general_query';
        const delegatedAgents: DelegatedAgentType[] = Array.isArray(parsed.delegatedAgents)
            ? Array.from(new Set(parsed.delegatedAgents.filter((a: any) => AGENTS.includes(a))))
            : [];
        const suggestedActions = sanitizeManagerActions(parsed.suggestedActions, {
            projectId,
            conversationIds: new Set(opportunities.map((o) => o.conversationId)),
        });

        // Auto-apply explicit milestone command if requested by the user & projectId is active
        if (projectId && parsed.milestoneCommand && typeof parsed.milestoneCommand === 'object') {
            const cmd = parsed.milestoneCommand;
            try {
                if (cmd.op === 'create' && cmd.title) {
                    const createdM = await MilestoneService.createMilestone(userId, projectId, {
                        title: String(cmd.title),
                        targetCount: Number(cmd.targetCount) || 30,
                        unit: String(cmd.unit || 'videos'),
                        cadence: cmd.cadence ? String(cmd.cadence) : null,
                    });
                    reply = `${reply}\n\nMilestone added: **${createdM.title}** (${createdM.targetCount} ${createdM.unit}).`.slice(0, 8000);
                } else if (cmd.op === 'delete') {
                    let targetId = cmd.milestoneId ? String(cmd.milestoneId).trim() : '';
                    if (!targetId && cmd.title) {
                        const existingList = await MilestoneService.listMilestones(userId, projectId, { includeCompleted: true });
                        const needle = String(cmd.title).trim().toLowerCase();
                        const match = existingList.find((m) => m.title.toLowerCase().includes(needle) || needle.includes(m.title.toLowerCase()));
                        if (match) targetId = match.id;
                    }
                    if (targetId) {
                        await MilestoneService.deleteMilestone(userId, targetId);
                        reply = `${reply}\n\nMilestone removed.`.slice(0, 8000);
                    }
                } else if (cmd.op === 'update' && cmd.milestoneId) {
                    await MilestoneService.updateMilestone(userId, String(cmd.milestoneId), {
                        title: cmd.title ? String(cmd.title) : undefined,
                        targetCount: cmd.targetCount ? Number(cmd.targetCount) : undefined,
                        completed: cmd.completed !== undefined ? Boolean(cmd.completed) : undefined,
                    });
                }
            } catch (err: any) {
                reply = `${reply}\n\nNote: ${String(err?.message || err)}`.slice(0, 8000);
            }
        }

        await db.managerMessage.create({ data: { conversationId: conversation.id, senderType: 'user', content: text } });
        const saved = await db.managerMessage.create({
            data: {
                conversationId: conversation.id,
                senderType: 'manager',
                content: reply,
                intent,
                suggestedActions: suggestedActions as any,
                delegatedAgent: delegatedAgents.join(',') || null,
            },
        });
        const nextSummary = compactConversationSummary(
            [...chronologicalHistory, { senderType: 'user', content: text, createdAt: new Date() }, { senderType: 'manager', content: reply, createdAt: new Date() }],
            conversation.summary,
        );
        await db.managerConversation.updateMany({
            where: { id: conversation.id, userId },
            data: { updatedAt: new Date(), ...(nextSummary ? { summary: nextSummary } : {}) },
        });

        return { reply, intent, delegatedAgents, suggestedActions, conversationId: conversation.id, messageId: saved?.id };
    }

    /**
     * Runs an action chip the user confirmed. The project always comes from the action payload and is checked
     * against the caller's user before anything is written.
     */
    static async executeAction(userId: string, action: ManagerAction, deps: { regenerate?: PivotRegenerate; now?: Date; conversationId?: string } = {}) {
        requireUserId(userId);
        const payload = action?.payload && typeof action.payload === 'object' ? action.payload : {};
        let result: any;
        let summaryText = '';
        if (action?.type === 'update_calendar') {
            const projectId = await this.requireProject(userId, payload.projectId);
            if (!projectId) throw new SocialDomainError('VALIDATION_FAILED', 400, 'projectId is required');
            const proposal = CalendarSubagent.planCalendarPivot(
                userId,
                projectId,
                { fromDay: payload.fromDay, newWinningFormat: String(payload.format || ''), pivotReason: 'Requested in Trimqa Manager' },
                deps.now,
            );
            result = await CalendarSubagent.executeCalendarPivot(userId, projectId, proposal, deps);
            summaryText = `Calendar pivoted to ${String(payload.format || 'requested format')}.`;
        } else if (action?.type === 'apply_director_rule') {
            const projectId = await this.requireProject(userId, payload.projectId);
            result = await DirectorSubagent.applyEditingRule(userId, projectId || '', String(payload.rule || ''));
            summaryText = `Editing rule saved: "${String(payload.rule || '').slice(0, 120)}".`;
        } else if (action?.type === 'create_milestone') {
            const projectId = await this.requireProject(userId, payload.projectId);
            if (!projectId) throw new SocialDomainError('VALIDATION_FAILED', 400, 'projectId is required');
            result = await MilestoneService.createMilestone(userId, projectId, {
                title: String(payload.title || ''),
                targetCount: Number(payload.targetCount) || 30,
                unit: String(payload.unit || 'videos'),
                cadence: payload.cadence ? String(payload.cadence) : null,
            });
            summaryText = `Milestone created: "${String(payload.title || '').slice(0, 100)}".`;
        } else if (action?.type === 'update_milestone') {
            result = await MilestoneService.updateMilestone(userId, String(payload.milestoneId || ''), payload);
            summaryText = 'Milestone updated.';
        } else if (action?.type === 'delete_milestone') {
            result = await MilestoneService.deleteMilestone(userId, String(payload.milestoneId || ''));
            summaryText = 'Milestone deleted.';
        } else {
            throw new SocialDomainError('UNSUPPORTED_ACTION', 400, `Action "${String(action?.type)}" runs in the app, not on the server.`);
        }
        if (deps.conversationId && summaryText) {
            const db = getDb();
            const conv = await db.managerConversation.findFirst({ where: { id: String(deps.conversationId), userId }, select: { id: true } }).catch(() => null);
            if (conv) {
                await db.managerMessage.create({ data: { conversationId: conv.id, senderType: 'manager', content: summaryText, delegatedAgent: 'manager' } }).catch(() => {});
            }
        }
        return result;
    }
}
