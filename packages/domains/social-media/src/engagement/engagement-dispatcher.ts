import { getDb, timing } from '../publishing/http';
import { planEngagementActions } from './capabilities';
import { likeComment, replyToComment, sendDirectMessage, sendPrivateReply, checkUserFollows } from './platform-actions';
import { EngagementRateLimiter } from './rate-limiter';
import { SocialTokenVault } from '../publishing/token-vault';
import { InboundEngagementEvent, EngagementExecutionResult } from './types';
import { EngagementMatcher } from './engagement-matcher';
import { VAULT_ACCOUNT_SELECT } from '../tenant-scope';
import { generateWithTimeout, findForbiddenWords, loadBrandForReplies, requireEngagementLlm } from './engagement-ai';
import { ProjectPausedBillingError, assertProjectActiveForBilling } from '../project-billing-entitlement';

export class EngagementDispatcher {
    private static async loadPostContext(rule: any, event: InboundEngagementEvent): Promise<{ title: string; caption: string }> {
        const fromRule = rule?.socialPost;
        let title = typeof fromRule?.title === 'string' ? fromRule.title.trim() : '';
        let caption = typeof fromRule?.content === 'string' ? fromRule.content.trim() : '';
        const postId = rule?.postId || event.postId;
        if ((!title || !caption) && postId) {
            try {
                const post = await getDb().socialPost.findFirst({
                    where: { id: postId, userId: event.userId },
                    select: { title: true, content: true },
                });
                if (post) {
                    if (!title && typeof post.title === 'string') title = post.title.trim();
                    if (!caption && typeof post.content === 'string') caption = post.content.trim();
                }
            } catch {
                // ignore if socialPost unavailable in partial fake db
            }
        }
        return { title, caption };
    }

    private static async generateAiContextualMessage(
        kind: 'public_reply' | 'dm',
        rule: any,
        event: InboundEngagementEvent,
    ): Promise<string | null> {
        let llm;
        try {
            llm = await requireEngagementLlm(event.userId);
        } catch {
            return null;
        }
        const brand = await loadBrandForReplies(rule.projectId || event.projectId, event.userId);
        const postCtx = await this.loadPostContext(rule, event);
        const sender = event.senderName || (event.senderHandle ? `@${event.senderHandle.replace(/^@/, '')}` : 'there');
        const link = rule.actionDmDeliverableUrl ? String(rule.actionDmDeliverableUrl).trim() : '';

        const prompt =
            kind === 'public_reply'
                ? `Write a natural, helpful public comment reply on ${event.platform} to @${(event.senderHandle || 'user').replace(/^@/, '')}.
${brand.context ? `BRAND:\n${brand.context}\n` : ''}${postCtx.title ? `VIDEO/POST TITLE: ${postCtx.title}\n` : ''}${postCtx.caption ? `VIDEO/POST CAPTION: ${postCtx.caption.slice(0, 600)}\n` : ''}USER COMMENT: "${String(event.text || '').slice(0, 400)}"
Rules: 1-2 short sentences, zero emojis, direct and warm${brand.forbiddenWords.length ? `, never use: ${brand.forbiddenWords.join(', ')}` : ''}. Return ONLY the plain reply text.`
                : `Write a concise, helpful ${event.platform} Direct Message to ${sender} following their interaction.
${brand.context ? `BRAND:\n${brand.context}\n` : ''}${postCtx.title ? `VIDEO/POST TITLE: ${postCtx.title}\n` : ''}${postCtx.caption ? `VIDEO/POST CAPTION: ${postCtx.caption.slice(0, 600)}\n` : ''}THEIR MESSAGE/COMMENT: "${String(event.text || '').slice(0, 400)}"
${link ? `DELIVERABLE LINK TO INCLUDE EXACTLY ONCE: ${link}\n` : ''}Rules: 1-3 short sentences, zero emojis, no invented offers${brand.forbiddenWords.length ? `, never use: ${brand.forbiddenWords.join(', ')}` : ''}. Return ONLY the plain DM text.`;

        try {
            const raw = (await generateWithTimeout(llm, prompt, 250)).trim().replace(/^["']|["']$/g, '');
            if (!raw || findForbiddenWords(raw, brand.forbiddenWords).length > 0) return null;
            return raw;
        } catch {
            return null;
        }
    }
    /**
     * Replaces variable tokens in templates:
     * {name} -> recipient's display name or handle
     * {handle} -> recipient's username / handle
     * {deliverable_link} -> rule's deliverable URL
     */
    static interpolateTemplate(
        template: string,
        event: InboundEngagementEvent,
        deliverableUrl?: string,
        creatorAccount?: { username?: string | null; accountName?: string | null; platform?: string }
    ): string {
        if (!template || typeof template !== 'string') return '';
        let result = template;
        const senderHandle = event.senderHandle || 'friend';
        const name = event.senderName || (senderHandle.startsWith('@') ? senderHandle : `@${senderHandle}`);
        const handle = senderHandle.startsWith('@') ? senderHandle : `@${senderHandle}`;
        const rawHandle = senderHandle.replace(/^@/, '');
        const firstName = (event.senderName || rawHandle).split(' ')[0].replace(/^@/, '');
        const link = deliverableUrl || '';

        const creatorRaw = (creatorAccount?.username || creatorAccount?.accountName || '').replace(/^@/, '');
        const creatorHandle = creatorRaw ? `@${creatorRaw}` : '';
        let profileLink = '';
        if (creatorRaw) {
            if (event.platform === 'instagram') profileLink = `https://instagram.com/${creatorRaw}`;
            else if (event.platform === 'facebook') profileLink = `https://facebook.com/${creatorRaw}`;
            else if (event.platform === 'linkedin') profileLink = `https://linkedin.com/in/${creatorRaw}`;
            else if (event.platform === 'youtube') profileLink = `https://youtube.com/@${creatorRaw}`;
            else profileLink = `https://instagram.com/${creatorRaw}`;
        }

        result = result.replace(/\{name\}/gi, name);
        result = result.replace(/\{handle\}/gi, handle);
        result = result.replace(/\{username\}/gi, handle);
        result = result.replace(/\{firstname\}/gi, firstName);
        result = result.replace(/\{deliverable_link\}/gi, link);
        result = result.replace(/\{link\}/gi, link);
        result = result.replace(/\{url\}/gi, link);
        result = result.replace(/\{profile_link\}/gi, profileLink);
        result = result.replace(/\{profile_url\}/gi, profileLink);
        result = result.replace(/\{follow_link\}/gi, profileLink);
        result = result.replace(/\{creator_handle\}/gi, creatorHandle || handle);
        return result.trim();
    }

    /**
     * Convenient overload for direct string parameter interpolation
     */
    static interpolateDmTemplate(template: string, name: string, handle: string, deliverableUrl?: string): string {
        return this.interpolateTemplate(
            template,
            {
                userId: '',
                socialAccountId: '',
                platform: 'instagram',
                eventType: 'comment',
                senderId: '',
                senderHandle: handle,
                senderName: name,
                text: '',
            },
            deliverableUrl
        );
    }

    /**
     * Selects a public comment reply from configured rotating templates to prevent spam flags ('' when none are set).
     * Interpolates {name}, {handle}, {firstname}, {link}, {deliverable_link}, {url}.
     */
    static pickRotatingPublicReply(
        templates: string[],
        recipientHandle: string,
        opts: { event?: InboundEngagementEvent; deliverableUrl?: string; platform?: string } = {}
    ): string {
        const cleanHandle = (recipientHandle || 'there').startsWith('@') ? recipientHandle : `@${recipientHandle || 'there'}`;
        const validTemplates = (templates || []).filter((t) => t && typeof t === 'string' && t.trim().length > 0);
        // No templates configured → no public reply. The brand's words are never invented for it.
        if (!validTemplates.length) return '';
        const template = validTemplates[Math.floor(Math.random() * validTemplates.length)];

        if (opts.event) {
            return this.interpolateTemplate(template, opts.event, opts.deliverableUrl);
        }

        let res = template.replace(/\{handle\}/gi, cleanHandle).replace(/\{name\}/gi, cleanHandle).replace(/\{username\}/gi, cleanHandle);
        if (opts.deliverableUrl) {
            res = res.replace(/\{link\}/gi, opts.deliverableUrl).replace(/\{url\}/gi, opts.deliverableUrl).replace(/\{deliverable_link\}/gi, opts.deliverableUrl);
        }
        return res.trim();
    }

    /**
     * Runs a matched rule for one comment / DM:
     * 1. one-DM-per-user-per-post guard (DB history + a short Redis claim against concurrent deliveries)
     * 2. per-platform capability plan (unsupported actions are skipped with a logged reason; IG/FB 7-day private-reply
     *    window and "one message until the user replies")
     * 3. token from the encrypted vault only
     * 4. per-account leaky-bucket rate limit: when full, the whole event is stored as `rate_limited` with its payload and
     *    retried by `retryDeferred()` (scheduler tick); nothing is dropped
     * 5. real provider calls; only confirmed actions are reported/counted
     * 6. audit log + counters (user-scoped writes)
     */
    static async executeEngagement(rule: any, event: InboundEngagementEvent, opts: { existingLogId?: string; attempts?: number } = {}): Promise<EngagementExecutionResult> {
        const db = getDb();
        const nowMs = timing.now();
        const outcome: EngagementExecutionResult = { matched: true, ruleId: rule.id, ruleName: rule.name, commentLiked: false, actions: [] };
        const mediaKey = event.mediaId || event.postId || null;
        const dedupTarget = mediaKey || event.commentId;

        const writeLog = async (status: string, extra: Record<string, any> = {}) => {
            const failureNotes = (outcome.actions || [])
                .filter((a) => a.status === 'failed')
                .map((a) => `${a.action}: ${a.reason}`)
                .join('; ');
            const finalStatus = outcome.followStatus === 'pending' ? 'pending_follow' : status;
            const cleanError = status === 'success' || status === 'skipped' || status === 'duplicate_skipped'
                ? null
                : (outcome.error || failureNotes || null);
            const data = {
                status: finalStatus,
                followStatus: outcome.followStatus || (rule.requireFollow ? 'pending' : null),
                beforeDmSent: outcome.beforeDmSent || null,
                commentLiked: outcome.commentLiked,
                publicReplySent: outcome.publicReplySent || null,
                dmSent: outcome.dmSent || null,
                errorMessage: cleanError,
                ...extra,
            };
            try {
                if (opts.existingLogId) {
                    await db.socialInteractionLog.updateMany({ where: { id: opts.existingLogId, userId: event.userId }, data });
                } else {
                    await db.socialInteractionLog.create({
                        data: {
                            userId: event.userId,
                            ruleId: rule.id,
                            socialAccountId: event.socialAccountId,
                            platform: event.platform,
                            platformCommentId: event.commentId || null,
                            platformMediaId: mediaKey,
                            recipientId: event.senderId,
                            recipientHandle: event.senderHandle,
                            ...data,
                        },
                    });
                }
            } catch (err: any) {
                console.warn(`[EngagementDispatcher] audit log write failed: ${err.message}`);
            }
        };

        // 1. Account of the event's user only; tokens only from the vault.
        const account = await db.socialAccount.findFirst({ where: { id: event.socialAccountId, userId: event.userId }, select: VAULT_ACCOUNT_SELECT });
        if (!account) {
            outcome.error = `Social account ${event.socialAccountId} not found`;
            return outcome;
        }

        const effectiveProjectId = rule.projectId || account.projectId || event.projectId;
        if (effectiveProjectId) {
            try {
                await assertProjectActiveForBilling(db, event.userId, effectiveProjectId);
            } catch (billErr: any) {
                if (billErr instanceof ProjectPausedBillingError || billErr?.code === 'PROJECT_PAUSED_BILLING') {
                    outcome.skippedReason = 'project_paused_billing';
                    outcome.error = billErr.message;
                    return outcome;
                }
                throw billErr;
            }
        }

        // 2. One DM per user per post (per rule): DB history, then a claim so parallel deliveries cannot both pass.
        if (await EngagementMatcher.isDuplicate(event.userId, rule.id, event.senderId, dedupTarget)) {
            outcome.skippedReason = 'duplicate';
            if (opts.existingLogId) await writeLog('duplicate_skipped', { nextAttemptAt: null });
            return outcome;
        }
        const claimKey = EngagementMatcher.buildDedupKey(event.userId, rule.id, event.senderId, dedupTarget);
        if (!(await EngagementRateLimiter.claim(claimKey, 10 * 60_000))) {
            outcome.skippedReason = 'duplicate';
            return outcome;
        }

        try {
            // 3. Capability plan with the sender's messaging history.
            const conv = await db.socialConversation.findFirst({
                where: { userId: event.userId, platform: event.platform, platformThreadId: event.senderId },
                select: { id: true },
            });
            let lastUser: number | null = null;
            let lastBusiness: number | null = null;
            if (conv) {
                const msgs = await db.socialMessage.findMany({ where: { conversationId: conv.id }, orderBy: { createdAt: 'desc' }, take: 20 });
                for (const m of msgs) {
                    const t = new Date(m.createdAt).getTime();
                    if (m.senderType === 'participant') lastUser = Math.max(lastUser ?? 0, t);
                    else lastBusiness = Math.max(lastBusiness ?? 0, t);
                }
            }
            if (event.eventType === 'dm') lastUser = Math.max(lastUser ?? 0, event.timestamp || nowMs);
            const plan = planEngagementActions(event.platform, rule, event, {
                commentAtMs: event.timestamp,
                lastUserMessageAtMs: lastUser,
                lastBusinessMessageAtMs: lastBusiness,
                nowMs,
            });
            for (const p of plan) {
                if (!p.run && p.skipReason !== 'not_configured_on_rule') {
                    outcome.actions!.push({ action: p.action, status: 'skipped', reason: p.detail ? `${p.skipReason} (${p.detail})` : String(p.skipReason) });
                }
            }
            const toRun = plan.filter((p) => p.run);
            if (!toRun.length) {
                await writeLog('skipped', { nextAttemptAt: null });
                return outcome;
            }

            // 4. Token.
            let token: string;
            try {
                token = await SocialTokenVault.getAccessToken(account);
            } catch (err: any) {
                outcome.error = `No usable credentials for this account: ${err.message}`;
                await writeLog('failed', { nextAttemptAt: null });
                return outcome;
            }

            // 5. Rate limit: all planned actions or none; otherwise defer the whole event.
            const decision = await EngagementRateLimiter.take(account.id, toRun.length, nowMs);
            if (!decision.allowed) {
                const attempts = (opts.attempts ?? 0) + 1;
                outcome.skippedReason = 'rate_limited';
                outcome.retryAfterMs = decision.retryAfterMs;
                await writeLog(attempts > MAX_DEFER_ATTEMPTS ? 'failed' : 'rate_limited', {
                    attempts,
                    nextAttemptAt: new Date(nowMs + decision.retryAfterMs),
                    payload: { kind: 'rule', ruleId: rule.id, event },
                    errorMessage: `rate limited (${EngagementRateLimiter.limitPerMinute()}/min per account); retry in ${Math.ceil(decision.retryAfterMs / 1000)}s`,
                });
                return outcome;
            }

            // 6. Execute.
            const run = async (action: 'like' | 'reply' | 'dm', fn: () => Promise<void>) => {
                try {
                    await fn();
                    outcome.actions!.push({ action, status: 'sent' });
                    return true;
                } catch (err: any) {
                    const msg = String(err?.message || err);
                    // Instagram Graph API does not support liking comments on many endpoints ("Unsupported post request"),
                    // and Private Replies cannot be sent to nested replies, >7d comments, or already-replied comments.
                    // Classify those permanent Meta platform rejections cleanly as skipped rather than bogus partial errors.
                    if (
                        action === 'like' &&
                        event.platform === 'instagram' &&
                        /unsupported post request|does not support this operation|does not exist, cannot be loaded/i.test(msg)
                    ) {
                        outcome.actions!.push({ action, status: 'skipped', reason: 'unsupported_on_platform' });
                        return false;
                    }
                    if (
                        action === 'dm' &&
                        event.platform === 'instagram' &&
                        /invalid for a private reply|outside.*window|private reply.*not allowed/i.test(msg)
                    ) {
                        outcome.actions!.push({ action, status: 'skipped', reason: 'private_reply_ineligible' });
                        return false;
                    }
                    outcome.actions!.push({ action, status: 'failed', reason: msg.slice(0, 300) });
                    return false;
                }
            };
            for (const p of toRun) {
                if (p.action === 'like') {
                    if (await run('like', () => likeComment(event.platform, account, event.commentId!, token))) outcome.commentLiked = true;
                } else if (p.action === 'reply') {
                    const hasManualReply = Array.isArray(rule.actionPublicReplies) && rule.actionPublicReplies.some((r: any) => typeof r === 'string' && r.trim().length > 0);
                    const wantsAiReply =
                        rule.actionAiPublicReply !== undefined && rule.actionAiPublicReply !== null
                            ? Boolean(rule.actionAiPublicReply)
                            : Boolean(rule.actionEnableAiAgent);
                    const text = hasManualReply
                        ? this.pickRotatingPublicReply(rule.actionPublicReplies, event.senderHandle, {
                              event,
                              deliverableUrl: rule.actionDmDeliverableUrl,
                              platform: event.platform,
                          })
                        : (wantsAiReply ? (await this.generateAiContextualMessage('public_reply', rule, event)) || '' : '');
                    if (!text) {
                        outcome.actions!.push({ action: 'reply', status: 'skipped', reason: 'no_ai_or_reply_template' });
                    } else if (await run('reply', () => replyToComment(event.platform, account, event.commentId!, text, token, event.mediaId))) {
                        outcome.publicReplySent = text;
                    }
                } else {
                    const isFollowGated = Boolean(rule.requireFollow);
                    let isFollowing: boolean | null = null;
                    if (isFollowGated) {
                        try {
                            isFollowing = await checkUserFollows(event.platform, account, event.senderId, token);
                        } catch {
                            isFollowing = null;
                        }
                    }

                    if (isFollowGated && isFollowing !== true) {
                        const existingPending = await db.socialInteractionLog.findFirst({
                            where: {
                                userId: event.userId,
                                ruleId: rule.id,
                                recipientId: event.senderId,
                                status: 'pending_follow',
                                ...(dedupTarget ? { OR: [{ platformMediaId: dedupTarget }, { platformCommentId: dedupTarget }] } : {}),
                            },
                            select: { id: true },
                        });

                        if (existingPending) {
                            outcome.actions!.push({ action: 'dm', status: 'skipped', reason: 'already_sent_follow_gate_prompt' });
                        } else {
                            const defaultBefore = "Hey {name}! To unlock your reward link, please follow {creator_handle} first: {profile_link}\nOnce followed, reply 'DONE' or tap below to receive your link instantly.";
                            const template = rule.actionDmBeforeFollowTemplate || defaultBefore;
                            const text = this.interpolateTemplate(template, event, undefined, account);
                            const quickReplies = [{ title: "I've Followed", payload: 'CONFIRM_FOLLOW' }];
                            const creatorRaw = (account.username || account.accountName || '').replace(/^@/, '');
                            const profileLink = event.platform === 'instagram' && creatorRaw
                                ? `https://instagram.com/${creatorRaw}`
                                : '';
                            const buttons = [
                                ...(profileLink ? [{ title: `Follow @${creatorRaw}`.slice(0, 20), url: profileLink }] : []),
                                { title: "I've Followed", payload: 'CONFIRM_FOLLOW' },
                            ];
                            const ok = await run('dm', () =>
                                event.eventType === 'dm'
                                    ? sendDirectMessage(event.platform, account, event.senderId, text, token, quickReplies, buttons)
                                    : sendPrivateReply(event.platform, account, event.commentId!, event.senderId, text, token, quickReplies)
                            );
                            if (ok) {
                                outcome.dmSent = text;
                                outcome.beforeDmSent = text;
                                outcome.followStatus = 'pending';
                            }
                        }
                    } else {
                        const template = (isFollowGated && rule.actionDmAfterFollowTemplate)
                            ? rule.actionDmAfterFollowTemplate
                            : rule.actionDmTemplate;
                        const text =
                            template && String(template).trim().length > 0
                                ? this.interpolateTemplate(template, event, rule.actionDmDeliverableUrl, account)
                                : (await this.generateAiContextualMessage('dm', rule, event)) || '';
                        if (!text) {
                            outcome.actions!.push({ action: 'dm', status: 'skipped', reason: 'no_ai_or_dm_template' });
                        } else {
                            const ok = await run('dm', () =>
                                event.eventType === 'dm'
                                    ? sendDirectMessage(event.platform, account, event.senderId, text, token)
                                    : sendPrivateReply(event.platform, account, event.commentId!, event.senderId, text, token)
                            );
                            if (ok) {
                                outcome.dmSent = text;
                                if (isFollowGated) outcome.followStatus = 'verified';
                            }
                        }
                    }
                }
            }

            // 7. Record the DM or public reply in the conversation thread (so the inbox sees it).
            if (outcome.dmSent) {
                try {
                    const thread = await db.socialConversation.upsert({
                        where: { userId_platform_platformThreadId: { userId: event.userId, platform: event.platform, platformThreadId: event.senderId } },
                        update: { lastMessageSnippet: outcome.dmSent.substring(0, 120), lastMessageAt: new Date(nowMs), aiAgentActive: Boolean(rule.actionEnableAiAgent) },
                        create: {
                            userId: event.userId,
                            projectId: rule.projectId || event.projectId || null,
                            socialAccountId: event.socialAccountId,
                            platform: event.platform,
                            platformThreadId: event.senderId,
                            participantName: event.senderName || event.senderHandle,
                            participantHandle: event.senderHandle,
                            lastMessageSnippet: outcome.dmSent.substring(0, 120),
                            lastMessageAt: new Date(nowMs),
                            isRead: true,
                            aiAgentActive: Boolean(rule.actionEnableAiAgent),
                        },
                    });
                    await db.socialMessage.create({ data: { conversationId: thread.id, senderType: 'ai_bot', content: outcome.dmSent } });
                } catch (err: any) {
                    console.warn(`[EngagementDispatcher] conversation sync warning: ${err.message}`);
                }
            } else if (outcome.publicReplySent && event.commentId) {
                try {
                    const thread = await db.socialConversation.findFirst({
                        where: { userId: event.userId, platform: event.platform, platformThreadId: `comment:${event.commentId}` },
                    });
                    if (thread) {
                        await db.socialConversation.update({
                            where: { id: thread.id },
                            data: { lastMessageSnippet: outcome.publicReplySent.substring(0, 120), lastMessageAt: new Date(nowMs) },
                        });
                        await db.socialMessage.create({
                            data: { conversationId: thread.id, senderType: 'ai_bot', content: outcome.publicReplySent },
                        });
                    }
                } catch (err: any) {
                    console.warn(`[EngagementDispatcher] public reply thread sync warning: ${err.message}`);
                }
            }

            // 8. Audit + counters (only confirmed actions count).
            const sent = outcome.actions!.filter((a) => a.status === 'sent').length;
            const failures = outcome.actions!.filter((a) => a.status === 'failed');
            const status = failures.length === 0 ? 'success' : sent > 0 ? 'partial' : 'failed';
            if (status === 'failed') outcome.error = failures.map((a) => `${a.action}: ${a.reason}`).join('; ');
            await writeLog(status, { nextAttemptAt: null });
            await db.socialEngagementRule
                .updateMany({
                    where: { id: rule.id, userId: event.userId },
                    data: {
                        statsTriggeredCount: { increment: 1 },
                        ...(outcome.dmSent ? { statsDmsSentCount: { increment: 1 } } : {}),
                        ...(outcome.commentLiked ? { statsCommentsLiked: { increment: 1 } } : {}),
                    },
                })
                .catch(() => null);
            if (status !== 'failed' && outcome.followStatus !== 'pending') EngagementMatcher.recordDeduplication(event.userId, rule.id, event.senderId, dedupTarget);
            return outcome;
        } finally {
            await EngagementRateLimiter.release(claimKey);
        }
    }

    /**
     * Re-runs rate-limited events whose retry time has come (called from the publishing scheduler tick).
     * Rows are claimed with a conditional update, so several workers never replay the same event.
     */
    /**
     * Resolves a pending follow-gate interaction when an inbound message arrives:
     * Verifies follower status via User Profile API; if verified or user confirms, delivers reward DM.
     */
    static async resolveFollowGate(
        pendingLog: any,
        event: InboundEngagementEvent,
        account: any
    ): Promise<boolean> {
        const db = getDb();
        const rule = pendingLog.rule || (pendingLog.ruleId ? await db.socialEngagementRule.findFirst({ where: { id: pendingLog.ruleId } }) : null);
        if (!rule) return false;
        let token: string;
        try {
            token = await SocialTokenVault.getAccessToken(account);
        } catch {
            return false;
        }

        const creatorRaw = (account.username || account.accountName || '').replace(/^@/, '');
        const profileLink = event.platform === 'instagram' && creatorRaw ? `https://instagram.com/${creatorRaw}` : '';

        let isFollowing = await checkUserFollows(account.platform, account, event.senderId, token);
        const textLower = (event.text || '').toLowerCase().trim();
        const isConfirmationText =
            textLower === 'confirm_follow' ||
            /^(done|followed|following|i followed|i've followed|ive followed|i'm following|confirm|yes|ok|👍|✅)/i.test(textLower) ||
            textLower.includes('followed') ||
            textLower.includes('done');

        if (isFollowing === true || (isFollowing === null && isConfirmationText)) {
            const rewardTemplate = rule.actionDmAfterFollowTemplate || rule.actionDmTemplate;
            const rewardText =
                rewardTemplate && String(rewardTemplate).trim().length > 0
                    ? this.interpolateTemplate(rewardTemplate, event, rule.actionDmDeliverableUrl, account)
                    : (await this.generateAiContextualMessage('dm', rule, event)) || '';
            if (!rewardText) return false;

            const rewardUrl = typeof rule.actionDmDeliverableUrl === 'string' && rule.actionDmDeliverableUrl.startsWith('https://')
                ? [{ title: 'Open Reward Link', url: rule.actionDmDeliverableUrl.trim() }]
                : undefined;

            try {
                await sendDirectMessage(account.platform, account, event.senderId, rewardText, token, undefined, rewardUrl);
            } catch (err: any) {
                console.warn(`[EngagementDispatcher] Failed delivering follow reward: ${err.message}`);
                return false;
            }

            try {
                await db.socialInteractionLog.update({
                    where: { id: pendingLog.id },
                    data: {
                        status: 'success',
                        followStatus: 'verified',
                        dmSent: rewardText,
                    },
                });
                await db.socialEngagementRule.updateMany({
                    where: { id: rule.id, userId: event.userId },
                    data: {
                        statsDmsSentCount: { increment: 1 },
                        statsLeadsConverted: { increment: 1 },
                    },
                });
            } catch {}

            const dedupTarget = pendingLog.platformMediaId || pendingLog.platformCommentId;
            EngagementMatcher.recordDeduplication(event.userId, rule.id, event.senderId, dedupTarget);

            try {
                const thread = await db.socialConversation.upsert({
                    where: { userId_platform_platformThreadId: { userId: event.userId, platform: event.platform, platformThreadId: event.senderId } },
                    update: { lastMessageSnippet: rewardText.substring(0, 120), lastMessageAt: new Date(), aiAgentActive: Boolean(rule.actionEnableAiAgent) },
                    create: {
                        userId: event.userId,
                        projectId: rule.projectId || account.projectId || null,
                        socialAccountId: account.id,
                        platform: event.platform,
                        platformThreadId: event.senderId,
                        participantName: event.senderName || event.senderHandle,
                        participantHandle: event.senderHandle,
                        lastMessageSnippet: rewardText.substring(0, 120),
                        lastMessageAt: new Date(),
                        isRead: true,
                        aiAgentActive: Boolean(rule.actionEnableAiAgent),
                    },
                });
                await db.socialMessage.create({ data: { conversationId: thread.id, senderType: 'ai_bot', content: rewardText } });
            } catch {}

            return true;
        } else {
            // Avoid spamming follow reminder on repeated unrelated questions unless user explicitly taps/types confirmation
            const existingPayload = (pendingLog.payload && typeof pendingLog.payload === 'object') ? pendingLog.payload : {};
            const alreadyReminded = Boolean((existingPayload as any).followReminderSent);
            if (alreadyReminded && !isConfirmationText) {
                return false;
            }
            const remindText = `Almost there! Follow @${creatorRaw || 'our page'} first, then tap "I've Followed" to unlock your link.${profileLink ? ` ${profileLink}` : ''}`;
            const remindButtons = [
                ...(profileLink ? [{ title: `Follow @${creatorRaw}`.slice(0, 20), url: profileLink }] : []),
                { title: "I've Followed", payload: 'CONFIRM_FOLLOW' },
            ];
            try {
                await sendDirectMessage(
                    account.platform,
                    account,
                    event.senderId,
                    remindText,
                    token,
                    [{ title: "I've Followed", payload: 'CONFIRM_FOLLOW' }],
                    remindButtons,
                );
                await db.socialInteractionLog
                    .updateMany({
                        where: { id: pendingLog.id },
                        data: { payload: { ...existingPayload, followReminderSent: true } },
                    })
                    .catch(() => null);
            } catch {}
            return true;
        }
    }

    /**
     * Unified inbound DM dispatch cascade shared by real-time webhooks and Inbox sync polling:
     * 1) Active `pending_follow` verification/reminder
     * 2) Matching `dm_inbound` rules (skipping `duplicate` ones so catch-all rules never starve follow-ups)
     * 3) Conversational AI Inbox Auto-Reply (`AiEngagementAgent.handleIncomingDm`)
     */
    static async dispatchInboundDmCascade(params: {
        userId: string;
        account: any;
        conversation: any;
        event: InboundEngagementEvent;
        rawTextForAi: string;
        allowRuleMatching?: boolean;
    }): Promise<{ stage: 'follow_gate' | 'rule' | 'ai_inbox' | 'ignored'; error?: string }> {
        const db = getDb();
        const { userId, account, conversation, event, rawTextForAi, allowRuleMatching = true } = params;

        const pendingFollowLog = db.socialInteractionLog?.findFirst
            ? await db.socialInteractionLog
                  .findFirst({
                      where: {
                          userId,
                          socialAccountId: account.id,
                          recipientId: event.senderId,
                          status: 'pending_follow',
                      },
                      include: { rule: true },
                      orderBy: { createdAt: 'desc' },
                  })
                  .catch(() => null)
            : null;

        const pendingRule = pendingFollowLog
            ? (pendingFollowLog.rule ||
                  (pendingFollowLog.ruleId
                      ? await db.socialEngagementRule
                            .findFirst({ where: { id: pendingFollowLog.ruleId, userId } })
                            .catch(() => null)
                      : null))
            : null;

        if (pendingFollowLog && pendingRule && pendingRule.status === 'active') {
            const resolved = await this.resolveFollowGate(
                { ...pendingFollowLog, rule: pendingRule },
                event,
                account,
            ).catch((err: any) => {
                console.error('[EngagementDispatcher] resolveFollowGate failed:', err?.message);
                return false;
            });
            if (resolved) return { stage: 'follow_gate' };
        }

        if (allowRuleMatching) {
            const excludeRuleIds: string[] = [];
            while (true) {
                const rule = await EngagementMatcher.findMatchingRule(event, { excludeRuleIds }).catch(() => null);
                if (!rule) break;
                const outcome = await this.executeEngagement(rule, event).catch((err: any) => {
                    console.error('[EngagementDispatcher] DM rule failed:', err?.message);
                    return null;
                });
                if (outcome?.skippedReason === 'duplicate') {
                    excludeRuleIds.push(rule.id);
                    continue;
                }
                if (outcome) return { stage: 'rule' };
                break;
            }
        }

        if (conversation && !conversation.isHumanTakeover) {
            const { AiEngagementAgent } = require('./ai-engagement-agent');
            const r = await AiEngagementAgent.handleIncomingDm(conversation.id, rawTextForAi, userId).catch((err: any) => ({
                error: err?.message,
            }));
            return { stage: 'ai_inbox', error: r?.error };
        }
        return { stage: 'ignored' };
    }

    static async retryDeferred(opts: { limit?: number } = {}): Promise<{ retried: number }> {
        const db = getDb();
        const now = new Date(timing.now());
        const due = await db.socialInteractionLog.findMany({
            where: { status: 'rate_limited', nextAttemptAt: { lte: now } },
            orderBy: { nextAttemptAt: 'asc' },
            take: opts.limit ?? 25,
        });
        let retried = 0;
        for (const row of due) {
            const claimed = await db.socialInteractionLog.updateMany({ where: { id: row.id, userId: row.userId, status: 'rate_limited' }, data: { status: 'retrying' } });
            if (!claimed.count) continue;
            const payload = row.payload as any;
            const rule = payload?.ruleId ? await db.socialEngagementRule.findFirst({ where: { id: payload.ruleId, userId: row.userId } }) : null;
            if (!rule || rule.status !== 'active' || !payload?.event || payload.event.userId !== row.userId) {
                await db.socialInteractionLog.updateMany({ where: { id: row.id, userId: row.userId }, data: { status: 'failed', errorMessage: 'rule no longer active; deferred event discarded' } });
                continue;
            }
            await this.executeEngagement(rule, payload.event, { existingLogId: row.id, attempts: row.attempts ?? 0 });
            retried++;
        }
        return { retried };
    }
}

const MAX_DEFER_ATTEMPTS = 20;
