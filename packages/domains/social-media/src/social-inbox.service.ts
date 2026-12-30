import { prisma, requestContext } from '@workspace/db';
import { BrandVoiceService } from './brand-voice.service';
import { getDb } from './publishing/http';
import { SAFE_ACCOUNT_SELECT, SocialDomainError, assertOwnedProjectId, notFound, requireUserId } from './tenant-scope';
import { assertProjectActiveForBilling } from './project-billing-entitlement';

export interface IngestMessageDTO {
    socialAccountId: string;
    platform: 'instagram' | 'facebook' | 'linkedin';
    platformThreadId: string;
    participantName: string;
    participantHandle: string;
    participantAvatar?: string;
    messageContent: string;
    platformMessageId?: string;
    projectId?: string;
}

export class SocialInboxService {
    static async listConversations(filters?: { userId?: string; projectId?: string; platform?: string; isRead?: boolean; search?: string }) {
        const userId = filters?.userId || (requestContext.getStore()?.userId as string);
        if (!userId) throw new Error('User context required');

        const db = getDb();
        const cleanProjectId = typeof filters?.projectId === 'string' && filters.projectId.trim() ? filters.projectId.trim() : undefined;
        if (cleanProjectId) {
            await assertOwnedProjectId(db, userId, cleanProjectId);
        }
        const whereClause: any = {
            userId,
            NOT: [
                { platformThreadId: { startsWith: 'comment:' } },
                { platformThreadId: { startsWith: 'tag:' } },
            ],
        };
        if (cleanProjectId) {
            whereClause.projectId = cleanProjectId;
        }
        if (filters?.platform) whereClause.platform = filters.platform;
        if (filters?.isRead !== undefined) whereClause.isRead = filters.isRead;
        if (filters?.search && filters.search.trim()) {
            const query = filters.search.trim();
            whereClause.AND = [
                {
                    OR: [
                        { participantName: { contains: query, mode: 'insensitive' } },
                        { participantHandle: { contains: query, mode: 'insensitive' } },
                        { lastMessageSnippet: { contains: query, mode: 'insensitive' } },
                    ],
                },
            ];
        }

        const conversations = await db.socialConversation.findMany({
            where: whereClause,
            orderBy: { lastMessageAt: 'desc' },
            take: 100,
            include: {
                socialAccount: { select: { id: true, accountName: true, username: true, platform: true, aiInboxMode: true } },
                project: { select: { id: true, name: true } },
                messages: { orderBy: { createdAt: 'asc' }, take: 50 }
            }
        });

        return conversations;
    }

    static async getConversation(id: string) {
        const userId = requestContext.getStore()?.userId as string;
        const db = getDb();
        const conversation = await db.socialConversation.findUnique({
            where: { id },
            include: {
                socialAccount: { select: { ...SAFE_ACCOUNT_SELECT, aiInboxMode: true } },
                project: true,
                messages: { orderBy: { createdAt: 'asc' } }
            }
        });

        if (!conversation || conversation.userId !== userId) {
            throw notFound('Conversation');
        }

        // Mark as read
        if (!conversation.isRead) {
            await db.socialConversation.update({
                where: { id },
                data: { isRead: true }
            }).catch(() => null);
        }

        return conversation;
    }

    /**
     * Sends a reply on the real platform (DM or public comment reply) and records it only once the provider accepted
     * it. Rate-limited sends answer 429 RATE_LIMITED with `retryAfterMs`.
     */
    static async sendMessage(conversationId: string, content: string, senderType: 'agent' | 'ai_bot' = 'agent', userIdArg?: string) {
        const userId = requireUserId(userIdArg || (requestContext.getStore()?.userId as string));
        const db = getDb();
        if (typeof db.socialConversation?.findFirst === 'function') {
            const conv = await db.socialConversation.findFirst({
                where: { id: conversationId, userId },
                select: { id: true, projectId: true },
            });
            if (conv?.projectId) {
                await assertProjectActiveForBilling(db, userId, conv.projectId);
            }
        }
        const { sendToConversation } = require('./engagement/conversation-sender');
        const r = await sendToConversation(userId, conversationId, content, senderType === 'ai_bot' ? 'ai_bot' : 'agent');
        if (r.status === 'rate_limited') {
            const e: any = new SocialDomainError('RATE_LIMITED', 429, `Rate limit reached for this account; try again in ${Math.ceil(r.retryAfterMs / 1000)}s`);
            e.details = { retryAfterMs: r.retryAfterMs };
            throw e;
        }
        return getDb().socialMessage.findFirst({ where: { id: r.messageId, conversationId } });
    }

    /**
     * AI smart replies: 3 options from the user's AI, grounded in the project's brand profile.
     * No provider → 503 AI_NOT_CONFIGURED (never canned suggestions).
     */
    static async generateAiSmartReplies(conversationId: string) {
        const userId = requireUserId(requestContext.getStore()?.userId as string);
        const db = getDb();
        const conversation = await db.socialConversation.findFirst({ where: { id: conversationId, userId } });
        if (!conversation) throw notFound('Conversation');
        const ai = require('./engagement/engagement-ai');
        const llm = await ai.requireEngagementLlm(userId);
        const brand = await ai.loadBrandForReplies(conversation.projectId, userId);
        const history = await db.socialMessage.findMany({ where: { conversationId }, orderBy: { createdAt: 'desc' }, take: 8 });
        const transcript = history.reverse().map((m: any) => `${m.senderType === 'participant' ? 'USER' : 'BRAND'}: ${String(m.content).slice(0, 400)}`).join('\n');
        const prompt = `Suggest 3 different replies a ${conversation.platform} brand could send to the user's last message.
${brand.context ? `BRAND:\n${brand.context}\n` : ''}${brand.forbiddenWords.length ? `NEVER use: ${brand.forbiddenWords.join(', ')}\n` : ''}No invented prices, links or promises. Max 3 sentences each.
CONVERSATION:
${transcript || conversation.lastMessageSnippet || ''}
Return ONLY JSON: [{"tone": "short tone label", "text": "reply"}]`;
        const parsed = ai.parseLlmJson(await ai.generateWithTimeout(llm, prompt, 700));
        const suggestions = (Array.isArray(parsed) ? parsed : [])
            .map((s: any) => ({ tone: String(s?.tone || '').trim(), text: String(s?.text || '').trim() }))
            .filter((s: any) => s.text && !ai.findForbiddenWords(s.text, brand.forbiddenWords).length)
            .slice(0, 3);
        if (!suggestions.length) throw new SocialDomainError('AI_BAD_RESPONSE', 502, 'The AI provider returned no usable suggestions. Try again.');
        return { suggestions, brandToneApplied: brand.context ? 'project brand profile' : null };
    }

    /**
     * Converts a conversation into a CRM lead exactly once (idempotent): a second call returns the existing lead.
     */
    static async convertToCrmLead(conversationId: string, userIdArg?: string, contact: { email?: string; phone?: string } = {}) {
        const db = getDb();
        const userId = requireUserId(userIdArg || (requestContext.getStore()?.userId as string));
        const conversation = await db.socialConversation.findFirst({ where: { id: conversationId, userId } });
        if (!conversation) throw notFound('Conversation');

        if (conversation.convertedLeadId) {
            const existing = await db.lead.findFirst({ where: { id: conversation.convertedLeadId, userId } });
            if (existing) {
                const updates: any = {};
                if (contact.email && !existing.email) updates.email = contact.email;
                if (contact.phone && !existing.phone) updates.phone = contact.phone;
                const updated =
                    Object.keys(updates).length > 0
                        ? await db.lead.update({ where: { id: existing.id }, data: updates })
                        : existing;
                return { success: true, created: false, message: 'Conversation is already a CRM lead', lead: updated };
            }
        }

        const lead = await db.lead.create({
            data: {
                userId,
                projectId: conversation.projectId ?? null,
                name: conversation.participantName || `@${conversation.participantHandle}`,
                email: contact.email ?? null,
                phone: contact.phone ?? null,
                source: `Social (${String(conversation.platform).toUpperCase()})`,
                status: 'new',
                notes: `Captured from Social Inbox (${conversation.platform}): @${conversation.participantHandle}\nLast snippet: "${conversation.lastMessageSnippet || ''}"`,
            },
        });
        // Only the first writer links its lead; a concurrent second lead is removed again.
        const linked = await db.socialConversation.updateMany({
            where: { id: conversationId, userId, OR: [{ convertedLeadId: null }, { convertedLeadId: conversation.convertedLeadId ?? null }] },
            data: { convertedLeadId: lead.id },
        });
        if (!linked.count) {
            await db.lead.deleteMany({ where: { id: lead.id, userId } }).catch(() => null);
            const fresh = await db.socialConversation.findFirst({ where: { id: conversationId, userId } });
            const existing = fresh?.convertedLeadId ? await db.lead.findFirst({ where: { id: fresh.convertedLeadId, userId } }) : null;
            return { success: true, created: false, message: 'Conversation is already a CRM lead', lead: existing };
        }
        return { success: true, created: true, message: 'Converted conversation into a CRM lead', lead };
    }


    /**
     * Ingests an incoming message (or comment/mention) from a platform webhook into the database.
     * Upserts the conversation and inserts the message.
     */
    static async ingestMessage(dto: IngestMessageDTO & { userId: string }) {
        const db = getDb();
        const {
            userId,
            socialAccountId,
            platform,
            platformThreadId,
            participantName,
            participantHandle,
            participantAvatar,
            messageContent,
            platformMessageId,
            projectId,
        } = dto;

        // Upsert the conversation
        const conversation = await db.socialConversation.upsert({
            where: {
                userId_platform_platformThreadId: {
                    userId,
                    platform,
                    platformThreadId,
                },
            },
            update: {
                lastMessageSnippet: (messageContent || '').substring(0, 120),
                lastMessageAt: new Date(),
                isRead: false,
                ...(participantName ? { participantName } : {}),
                ...(participantHandle ? { participantHandle } : {}),
                ...(participantAvatar ? { participantAvatar } : {}),
            },
            create: {
                userId,
                projectId: projectId ?? null,
                socialAccountId,
                platform,
                platformThreadId,
                participantName: participantName || participantHandle || 'Participant',
                participantHandle: participantHandle || 'anonymous',
                participantAvatar: participantAvatar ?? null,
                lastMessageSnippet: (messageContent || '').substring(0, 120),
                lastMessageAt: new Date(),
                isRead: false,
            },
        });

        // Idempotent on the provider message id (Meta re-delivers webhooks).
        if (platformMessageId) {
            const existing = await db.socialMessage.findFirst({ where: { conversationId: conversation.id, platformMessageId } });
            if (existing) return { conversation, message: existing, duplicate: true };
        }

        // Insert the incoming message
        const message = await db.socialMessage.create({
            data: {
                conversationId: conversation.id,
                senderType: 'participant',
                content: messageContent || '',
                platformMessageId: platformMessageId ?? null,
            },
        });

        return { conversation, message, duplicate: false };
    }

    /**
     * Active sync of direct messages (DMs) from connected platform accounts (Instagram, Facebook Messenger, LinkedIn).
     * Comments belong to per-post comment analytics & engagement rules, keeping Inbox strictly DMs-only.
     */
    static async syncConversations(params: { userId: string; projectId?: string; platform?: string; includeSample?: boolean }) {

        const { userId, projectId, platform, includeSample } = params;
        if (!userId) throw new SocialDomainError('UNAUTHENTICATED', 401, 'User context required');

        const db = getDb();
        const { SocialTokenVault } = require('./publishing/token-vault');
        const { metaGraphUrl } = require('./publishing/config');
        const { providerFetch, readBody } = require('./publishing/http');
                const { LinkedInAdapter } = require('./adapters/linkedin.adapter');
                const { AiEngagementAgent } = require('./engagement/ai-engagement-agent');

        const where: any = { userId, isActive: true };
        if (projectId) {
            where.OR = [{ projectId }, { projectId: null }];
        }
        if (platform) where.platform = platform;

        const accounts = await db.socialAccount.findMany({ where });
        let syncedCount = 0;
        const notes: string[] = [];

        for (const acc of accounts) {
            const plat = String(acc.platform).toLowerCase();
            const targetProjectId = acc.projectId || projectId || undefined;

            let token: string;
            try {
                token = await SocialTokenVault.getAccessToken(acc);
            } catch (err: any) {
                notes.push(`Account ${acc.accountName || acc.id}: cannot decrypt token (${err?.message || 'missing'})`);
                continue;
            }

            const platformAccountId = acc.platformAccountId;
            if (!platformAccountId) continue;

            // ── 1. INSTAGRAM ──────────────────────────────────────────────────────────
            if (plat === 'instagram') {
                // 1A. Resolve both IG app-scoped id and messaging user_id (e.g. 2820... vs 1784...) so we never treat ourselves as the customer.
                const accMeta = (acc.metadata && typeof acc.metadata === 'object' ? acc.metadata : {}) as Record<string, any>;
                const selfIds = new Set<string>([String(platformAccountId)]);
                if (accMeta.igMessagingId) selfIds.add(String(accMeta.igMessagingId));
                if (accMeta.igUserId) selfIds.add(String(accMeta.igUserId));
                let selfHandle = String(acc.username || '').replace(/^@/, '').trim().toLowerCase();

                try {
                    const meUrl = metaGraphUrl('me?fields=id,user_id,username', token, 'instagram');
                    const meRes = await providerFetch('instagram', meUrl, {
                        headers: { Authorization: `Bearer ${token}` },
                        timeoutMs: 10_000,
                    });
                    const meBody = await readBody(meRes);
                    if (meRes.ok && meBody) {
                        if (meBody.id) selfIds.add(String(meBody.id));
                        if (meBody.user_id) {
                            const messagingId = String(meBody.user_id);
                            selfIds.add(messagingId);
                            if (accMeta.igMessagingId !== messagingId) {
                                await db.socialAccount.update({
                                    where: { id: acc.id },
                                    data: { metadata: { ...accMeta, igMessagingId: messagingId } },
                                }).catch(() => null);
                            }
                        }
                        if (!selfHandle && meBody.username) {
                            selfHandle = String(meBody.username).replace(/^@/, '').trim().toLowerCase();
                        }
                    }
                } catch (_) {}

                const isSelfParticipant = (p: any): boolean => {
                    if (!p) return false;
                    const pid = p.id ? String(p.id) : '';
                    const pUser = p.username ? String(p.username).replace(/^@/, '').trim().toLowerCase() : '';
                    if (pid && selfIds.has(pid)) return true;
                    if (selfHandle && pUser && pUser === selfHandle) return true;
                    return false;
                };

                // 1B. Direct Conversations & Message Thread History
                try {
                    const convUrl = metaGraphUrl(
                        `${encodeURIComponent(platformAccountId)}/conversations?platform=instagram&fields=id,updated_time,participants{id,username,name,profile_pic},messages{id,created_time,from,message,to}&limit=50`,
                        token,
                        'instagram'
                    );
                    const res = await providerFetch('instagram', convUrl, {
                        headers: { Authorization: `Bearer ${token}` },
                        timeoutMs: 15_000,
                    });
                    const body = await readBody(res);
                    if (res.ok && Array.isArray(body?.data)) {
                        for (const thread of body.data) {
                            const metaThreadId = String(thread.id || '');
                            if (!metaThreadId) continue;
                            const participants = Array.isArray(thread.participants?.data) ? thread.participants.data : [];
                            const other = participants.find((p: any) => !isSelfParticipant(p));
                            if (!other?.id) {
                                // Only self present in participants; inspect messages to find real counterparty
                                const msgsTmp = Array.isArray(thread.messages?.data) ? thread.messages.data : [];
                                const fromOther = msgsTmp.find((m: any) => m?.from && !isSelfParticipant(m.from))?.from;
                                if (!fromOther?.id) continue;
                                participants.push(fromOther);
                            }
                            const resolvedOther = participants.find((p: any) => !isSelfParticipant(p));
                            if (!resolvedOther?.id) continue;

                            const recipientIgsid = String(resolvedOther.id);
                            const participantHandle = resolvedOther.username
                                ? String(resolvedOther.username).replace(/^@/, '').trim()
                                : recipientIgsid;
                            const participantName = resolvedOther.name || resolvedOther.username || `User ${recipientIgsid.slice(-4)}`;
                            const participantAvatar =
                                resolvedOther.profile_pic ||
                                (participantHandle && !/^\d+$/.test(participantHandle)
                                    ? `https://unavatar.io/instagram/${participantHandle}?fallback=https://api.dicebear.com/7.x/initials/png?seed=${encodeURIComponent(participantHandle)}`
                                    : `https://api.dicebear.com/7.x/initials/png?seed=${encodeURIComponent(participantName)}`);

                            const msgs = Array.isArray(thread.messages?.data) ? thread.messages.data : [];
                            const latest = msgs[0];
                            const latestIsFromMe = Boolean(latest?.from && isSelfParticipant(latest.from));
                            const snippet = latest?.message || (latestIsFromMe ? '[Sent attachment]' : '[Direct Message]');
                            const lastTime = thread.updated_time ? new Date(thread.updated_time) : (latest?.created_time ? new Date(latest.created_time) : new Date());

                            // Migrate any legacy row that saved the Base64 Meta thread ID (`aWdfZAG06...`) instead of the recipient IGSID.
                            const legacyConv = await db.socialConversation.findFirst({
                                where: { userId, platform: 'instagram', platformThreadId: metaThreadId },
                            });
                            const existingTarget = await db.socialConversation.findFirst({
                                where: { userId, platform: 'instagram', platformThreadId: recipientIgsid },
                            });
                            if (legacyConv && !existingTarget) {
                                await db.socialConversation.update({
                                    where: { id: legacyConv.id },
                                    data: { platformThreadId: recipientIgsid },
                                }).catch(() => null);
                            } else if (legacyConv && existingTarget && legacyConv.id !== existingTarget.id) {
                                await db.socialConversation.delete({ where: { id: legacyConv.id } }).catch(() => null);
                            }

                            const conversation = await db.socialConversation.upsert({
                                where: {
                                    userId_platform_platformThreadId: {
                                        userId,
                                        platform: 'instagram',
                                        platformThreadId: recipientIgsid,
                                    },
                                },
                                update: {
                                    lastMessageSnippet: snippet.substring(0, 120),
                                    lastMessageAt: lastTime,
                                    participantName,
                                    participantHandle,
                                    participantAvatar,
                                    ...(targetProjectId ? { projectId: targetProjectId } : {}),
                                },
                                create: {
                                    userId,
                                    projectId: targetProjectId ?? null,
                                    socialAccountId: acc.id,
                                    platform: 'instagram',
                                    platformThreadId: recipientIgsid,
                                    participantName,
                                    participantHandle,
                                    participantAvatar,
                                    lastMessageSnippet: snippet.substring(0, 120),
                                    lastMessageAt: lastTime,
                                    isRead: false,
                                },
                            });

                            // Ingest messages chronologically
                            const chronological = [...msgs].reverse();
                            const pmids = chronological.map((m: any) => String(m.id || '')).filter(Boolean);
                            let existingSet = new Set<string>();
                            if (pmids.length > 0) {
                                const existing = await db.socialMessage.findMany({
                                    where: { conversationId: conversation.id, platformMessageId: { in: pmids } },
                                    select: { platformMessageId: true },
                                });
                                existingSet = new Set(existing.map((e: any) => e.platformMessageId).filter(Boolean) as string[]);
                            }

                            const newMessages = [];
                            for (const m of chronological) {
                                const pmid = String(m.id || '');
                                if (!pmid) continue;
                                const isFromMe = Boolean(m.from && isSelfParticipant(m.from));
                                const senderType = isFromMe ? 'agent' : 'participant';
                                if (existingSet.has(pmid)) {
                                    // Repair senderType on previously misclassified outbound messages.
                                    await db.socialMessage.updateMany({
                                        where: { conversationId: conversation.id, platformMessageId: pmid, senderType: { not: senderType } },
                                        data: { senderType },
                                    }).catch(() => null);
                                    continue;
                                }
                                const content = m.message || (isFromMe ? '[Sent attachment]' : '[Received message]');
                                const createdAt = m.created_time ? new Date(m.created_time) : new Date();

                                newMessages.push({
                                    conversationId: conversation.id,
                                    senderType,
                                    content,
                                    platformMessageId: pmid,
                                    createdAt,
                                });
                            }

                            if (newMessages.length > 0) {
                                await db.socialMessage.createMany({
                                    data: newMessages,
                                    skipDuplicates: true,
                                });
                            }
                            syncedCount++;

                            const hasNewParticipantMsg = newMessages.some((m: any) => m.senderType === 'participant');
                            // Autonomous Follow-Gate -> DM Rule -> AI Engagement Agent when new participant DM arrives
                            if (hasNewParticipantMsg && !latestIsFromMe && snippet && !conversation.isHumanTakeover) {
                                dispatchSyncedInboundDm({
                                    userId,
                                    account: acc,
                                    conversation,
                                    senderId: recipientIgsid,
                                    senderHandle: participantHandle,
                                    senderName: participantName,
                                    text: snippet,
                                }).catch((err: any) => {
                                    console.warn(`[SyncAiAgent] IG DM automation failed for ${conversation.id}:`, err?.message);
                                });
                            }
                        }
                    } else if (body?.error) {
                        notes.push(`Instagram DMs: ${body.error.message || 'error'}`);
                    }
                } catch (err: any) {
                    console.warn('[SocialInboxSync] Instagram DMs fetch failed:', err?.message);
                    notes.push(`Instagram DMs sync: ${err?.message}`);
                }
            }

            // ── 2. FACEBOOK MESSENGER DMs ─────────────────────────────────────────────
            else if (plat === 'facebook') {
                try {
                    let fbConvUrl = metaGraphUrl(
                        `${encodeURIComponent(platformAccountId)}/conversations?platform=messenger&fields=id,updated_time,participants,messages{id,created_time,from,message,to}&limit=30`,
                        token,
                        'facebook'
                    );
                    let res = await providerFetch('facebook', fbConvUrl, {
                        headers: { Authorization: `Bearer ${token}` },
                        timeoutMs: 15_000,
                    });
                    let body = await readBody(res);
                    if (!res.ok || !Array.isArray(body?.data) || body.data.length === 0) {
                        const fallbackUrl = metaGraphUrl(
                            `${encodeURIComponent(platformAccountId)}/conversations?fields=id,updated_time,participants,messages{id,created_time,from,message,to}&limit=30`,
                            token,
                            'facebook'
                        );
                        const fbRes = await providerFetch('facebook', fallbackUrl, {
                            headers: { Authorization: `Bearer ${token}` },
                            timeoutMs: 15_000,
                        });
                        const fbBody = await readBody(fbRes);
                        if (fbRes.ok && Array.isArray(fbBody?.data)) {
                            res = fbRes;
                            body = fbBody;
                        }
                    }
                    if (res.ok && Array.isArray(body?.data)) {
                        for (const thread of body.data) {
                            const metaThreadId = String(thread.id || '');
                            if (!metaThreadId) continue;
                            const participants = Array.isArray(thread.participants?.data) ? thread.participants.data : [];
                            const other = participants.find((p: any) => String(p.id) !== platformAccountId);
                            if (!other?.id) continue;
                            const recipientPsid = String(other.id);
                            const participantName = other?.name || 'Facebook User';
                            const participantHandle = other?.name ? String(other.name).toLowerCase().replace(/\s+/g, '.') : recipientPsid;
                            const participantAvatar = `https://graph.facebook.com/${recipientPsid}/picture?type=square`;

                            const msgs = Array.isArray(thread.messages?.data) ? thread.messages.data : [];
                            const latest = msgs[0];
                            const snippet = latest?.message || '[Messenger Message]';
                            const lastTime = thread.updated_time ? new Date(thread.updated_time) : (latest?.created_time ? new Date(latest.created_time) : new Date());

                            const legacyFb = await db.socialConversation.findFirst({
                                where: { userId, platform: 'facebook', platformThreadId: metaThreadId },
                            });
                            const existingFb = await db.socialConversation.findFirst({
                                where: { userId, platform: 'facebook', platformThreadId: recipientPsid },
                            });
                            if (legacyFb && !existingFb) {
                                await db.socialConversation.update({
                                    where: { id: legacyFb.id },
                                    data: { platformThreadId: recipientPsid },
                                }).catch(() => null);
                            }

                            const conversation = await db.socialConversation.upsert({
                                where: {
                                    userId_platform_platformThreadId: {
                                        userId,
                                        platform: 'facebook',
                                        platformThreadId: recipientPsid,
                                    },
                                },
                                update: {
                                    lastMessageSnippet: snippet.substring(0, 120),
                                    lastMessageAt: lastTime,
                                    participantName,
                                    participantHandle,
                                    participantAvatar,
                                    ...(targetProjectId ? { projectId: targetProjectId } : {}),
                                },
                                create: {
                                    userId,
                                    projectId: targetProjectId ?? null,
                                    socialAccountId: acc.id,
                                    platform: 'facebook',
                                    platformThreadId: recipientPsid,
                                    participantName,
                                    participantHandle,
                                    participantAvatar,
                                    lastMessageSnippet: snippet.substring(0, 120),
                                    lastMessageAt: lastTime,
                                    isRead: false,
                                },
                            });

                            const chronological = [...msgs].reverse();
                            const newMessages = [];
                            for (const m of chronological) {
                                const pmid = String(m.id || '');
                                const isFromPage = String(m.from?.id) === platformAccountId;
                                const content = m.message || (isFromPage ? '[Sent message]' : '[Received message]');
                                newMessages.push({
                                    conversationId: conversation.id,
                                    senderType: isFromPage ? 'agent' : 'participant',
                                    content,
                                    platformMessageId: pmid || undefined,
                                    createdAt: m.created_time ? new Date(m.created_time) : new Date(),
                                });
                            }

                            if (newMessages.length > 0) {
                                await db.socialMessage.createMany({ data: newMessages, skipDuplicates: true });
                            }
                            syncedCount++;

                            const hasNewFbParticipantMsg = newMessages.some((m: any) => m.senderType === 'participant');
                            const latestIsUser = latest?.from?.id !== platformAccountId;
                            if (hasNewFbParticipantMsg && latestIsUser && snippet && !conversation.isHumanTakeover) {
                                dispatchSyncedInboundDm({
                                    userId,
                                    account: acc,
                                    conversation,
                                    senderId: recipientPsid,
                                    senderHandle: participantHandle,
                                    senderName: participantName,
                                    text: snippet,
                                }).catch((err: any) => {
                                    console.warn(`[SyncAiAgent] FB DM automation failed for ${conversation.id}:`, err?.message);
                                });
                            }
                        }
                    } else if (body?.error) {
                        notes.push(`Facebook DMs: ${body.error.message || 'error'}`);
                    }
                } catch (err: any) {
                    console.warn('[SocialInboxSync] Facebook DMs fetch failed:', err?.message);
                    notes.push(`Facebook DMs sync: ${err?.message}`);
                }
            }

            // ── 3. LINKEDIN DMs ───────────────────────────────────────────────────────
            else if (plat === 'linkedin') {
                try {
                    const { threads: dmThreads, warning } = await LinkedInAdapter.fetchDirectMessagesDetailed(platformAccountId, token, 25);
                    if (warning) notes.push(warning);
                    for (const thread of dmThreads) {
                        const threadId = String(thread.id || '');
                        if (!threadId) continue;
                        const msgs = Array.isArray(thread.messages) ? thread.messages : [];
                        const latest = msgs[0];
                        const latestText = latest?.body?.text || latest?.eventContent?.attributedBody?.text || latest?.text || '';
                        const snippet = String(latestText || '[LinkedIn Message]');
                        const otherParticipant = (Array.isArray(thread.participants) ? thread.participants : []).find(
                            (p: any) => !String(p).includes(platformAccountId)
                        );
                        const handleRaw = String(otherParticipant?.member || otherParticipant?.id || otherParticipant || 'linkedin.member').replace(/^urn:li:(person|organization):/, '');
                        const lastTime = thread.lastActivityAt ? new Date(thread.lastActivityAt) : new Date();

                        const conv = await db.socialConversation.upsert({
                            where: {
                                userId_platform_platformThreadId: {
                                    userId,
                                    platform: 'linkedin',
                                    platformThreadId: threadId,
                                },
                            },
                            update: {
                                lastMessageSnippet: snippet.substring(0, 120),
                                lastMessageAt: lastTime,
                                ...(targetProjectId ? { projectId: targetProjectId } : {}),
                            },
                            create: {
                                userId,
                                projectId: targetProjectId ?? null,
                                socialAccountId: acc.id,
                                platform: 'linkedin',
                                platformThreadId: threadId,
                                participantName: handleRaw || 'LinkedIn Member',
                                participantHandle: handleRaw || 'linkedin.member',
                                lastMessageSnippet: snippet.substring(0, 120),
                                lastMessageAt: lastTime,
                                isRead: false,
                            },
                        });

                        const chronological = [...msgs].reverse();
                        const newMsgs = [];
                        for (const m of chronological) {
                            const mid = String(m.entityUrn || m.id || '');
                            const senderUrn = String(m.from || m.sender || '');
                            const isFromMe = senderUrn.includes(platformAccountId);
                            const text = m.body?.text || m.eventContent?.attributedBody?.text || m.text || '';
                            if (!text) continue;
                            newMsgs.push({
                                conversationId: conv.id,
                                senderType: isFromMe ? 'agent' : 'participant',
                                content: String(text),
                                platformMessageId: mid || undefined,
                                createdAt: m.createdAt ? new Date(m.createdAt) : lastTime,
                            });
                        }
                        if (newMsgs.length > 0) {
                            await db.socialMessage.createMany({ data: newMsgs, skipDuplicates: true });
                        }
                        syncedCount++;
                    }
                } catch (err: any) {
                    console.warn('[SocialInboxSync] LinkedIn DMs fetch failed:', err?.message);
                    notes.push(`LinkedIn DMs sync: ${err?.message}`);
                }
            }


        }

        if (syncedCount === 0 && includeSample && accounts.length > 0) {
            await SocialInboxService.seedTestConversation(userId, projectId, accounts[0].id);
            syncedCount++;
            notes.push('Sample conversation seeded for verification.');
        }

        return {
            synced: syncedCount,
            accountsChecked: accounts.length,
            notes,
        };
    }

    /**
     * Seeds a realistic incoming test conversation for local verification.
     */
    static async seedTestConversation(userId: string, projectId?: string | null, socialAccountId?: string) {
        const db = getDb();
        const account = socialAccountId
            ? await db.socialAccount.findFirst({ where: { id: socialAccountId, userId } })
            : await db.socialAccount.findFirst({ where: { userId, platform: 'instagram', isActive: true } })
              || await db.socialAccount.findFirst({ where: { userId, isActive: true } });

        if (!account) {
            throw new SocialDomainError('ACCOUNT_NOT_FOUND', 404, 'No active social account found to connect test conversation to.');
        }

        const sid = account.id;
        const pid = projectId || account.projectId || undefined;

        return SocialInboxService.ingestMessage({
            userId,
            projectId: pid,
            socialAccountId: sid,
            platform: (account.platform as any) || 'instagram',
            platformThreadId: `test_${Date.now()}`,
            participantName: 'Alex Rivera',
            participantHandle: 'alex.rivera.brand',
            participantAvatar: 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?w=200&auto=format&fit=crop&q=80',
            messageContent: 'Hey! Loved your recent video on personal branding. Are you currently taking new 1-on-1 strategy clients?',
            platformMessageId: `msg_${Date.now()}`,
        });
    }
}

async function dispatchSyncedInboundDm(params: {
    userId: string;
    account: any;
    conversation: any;
    senderId: string;
    senderHandle: string;
    senderName: string;
    text: string;
}): Promise<void> {
    const { EngagementDispatcher } = require('./engagement/engagement-dispatcher');
    const { userId, account, conversation, senderId, senderHandle, senderName, text } = params;
    await EngagementDispatcher.dispatchInboundDmCascade({
        userId,
        account,
        conversation,
        event: {
            userId,
            projectId: account.projectId || undefined,
            socialAccountId: account.id,
            platform: account.platform,
            eventType: 'dm' as const,
            senderId,
            senderHandle,
            senderName,
            text,
            timestamp: Date.now(),
        },
        rawTextForAi: text,
        allowRuleMatching: true,
    });
}

