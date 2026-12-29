/**
 * Cross-platform Lead Discovery Scanner (IG, FB, YouTube, LinkedIn).
 * Scans BOTH DMs (socialConversation / socialMessage) AND comments across recent synced posts/videos,
 * extracting emails, phones/WhatsApp numbers, and buying-intent signals, then deduplicates into `Lead` /
 * `SocialConversation` so users can view, filter (Leads / Converted / All), and bulk-convert leads.
 */
import { getDb } from '../publishing/http';
import { dispatchSocialNotification } from '../notifications/notification-dispatcher';
import { requireUserId } from '../tenant-scope';

export interface LeadSignal {
    email: string | null;
    phone: string | null;
    intentMatched: string[];
    score: number;
    isLead: boolean;
}

const EMAIL_RE = /\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/i;
const PHONE_RE = /(?:\+?\d{1,3}[\s.-]?)?(?:\(?\d{2,5}\)?[\s.-]?)?\d{3,5}[\s.-]?\d{3,5}\b/;
const INTENT_KEYWORDS = [
    'price', 'pricing', 'cost', 'rate', 'rates', 'fee', 'fees', 'quote', 'budget',
    'interested', 'hire', 'book', 'booking', 'call', 'demo', 'agency', 'service', 'services',
    'collab', 'collaboration', 'sponsor', 'partnership', 'business', 'inquiry', 'enquiry',
    'contact', 'whatsapp', 'dm me', 'send details', 'send link', 'how much', 'help me',
    'email me', 'reach out', 'want to work', 'need this', 'looking for', 'available',
    'link please', 'send me', 'share link', 'info please', 'more info', 'details please',
    'how to buy', 'how to book', 'consultation', 'consult', 'appointment', 'package', 'packages',
    'charges', 'fee structure', 'number please', 'phone number',
    'kitne', 'bhejo', 'chahiye', 'baat karni', 'order', 'buy',
];

export function extractContactAndIntent(text: string): LeadSignal {
    const raw = String(text || '').trim();
    if (!raw) return { email: null, phone: null, intentMatched: [], score: 0, isLead: false };

    const emailMatch = EMAIL_RE.exec(raw);
    const email = emailMatch ? emailMatch[0].toLowerCase() : null;

    let phone: string | null = null;
    const phoneMatch = PHONE_RE.exec(raw);
    if (phoneMatch) {
        const digits = phoneMatch[0].replace(/\D/g, '');
        if (digits.length >= 10 && digits.length <= 15) {
            phone = phoneMatch[0].trim();
        }
    }

    const lower = raw.toLowerCase();
    const intentMatched = INTENT_KEYWORDS.filter((kw) => lower.includes(kw));

    let score = 0;
    if (email) score += 50;
    if (phone) score += 45;
    if (intentMatched.length > 0) score += Math.min(40, intentMatched.length * 18);

    const isLead = Boolean(email || phone || intentMatched.length > 0);
    return {
        email,
        phone,
        intentMatched: intentMatched.slice(0, 6),
        score: Math.min(100, score),
        isLead,
    };
}

export function buildPlatformProfileUrl(platform: string, handleOrId: string, fallbackUrl?: string | null): string {
    if (fallbackUrl && /^https?:\/\//i.test(fallbackUrl)) return fallbackUrl;
    const raw = String(handleOrId || '').trim();
    if (!raw) return '';
    const clean = raw.replace(/^@/, '').trim();
    switch (String(platform || '').toLowerCase()) {
        case 'instagram':
            return clean && !/^\d{10,}$/.test(clean) ? `https://www.instagram.com/${encodeURIComponent(clean)}/` : '';
        case 'facebook':
            return clean ? `https://www.facebook.com/${encodeURIComponent(clean)}` : '';
        case 'youtube':
            if (/^UC[A-Za-z0-9_-]{16,}$/.test(clean)) return `https://www.youtube.com/channel/${encodeURIComponent(clean)}`;
            return clean ? `https://www.youtube.com/@${encodeURIComponent(clean)}` : '';
        case 'linkedin':
            return clean ? `https://www.linkedin.com/in/${encodeURIComponent(clean)}` : '';
        default:
            return '';
    }
}

export interface LeadMetadataTag {
    projectId?: string | null;
    platform: string;
    handle: string;
    profileUrl?: string | null;
    sourceKind: 'dm' | 'comment';
    sourcePostId?: string | null;
    recipientId?: string | null;
    sourcePostTitle?: string | null;
    sourcePostUrl?: string | null;
    sourceCommentId?: string | null;
    snippet?: string | null;
    summary?: string | null;
}

const META_PREFIX = '[180LEAD]';

export function encodeLeadNotes(meta: LeadMetadataTag): string {
    return `${META_PREFIX}${JSON.stringify(meta)}`;
}

export function decodeLeadNotes(notes: string | null | undefined): { meta: LeadMetadataTag | null; plainNotes: string | null } {
    const raw = String(notes || '').trim();
    if (!raw) return { meta: null, plainNotes: null };
    if (raw.startsWith(META_PREFIX)) {
        try {
            const parsed = JSON.parse(raw.slice(META_PREFIX.length)) as LeadMetadataTag;
            return { meta: parsed, plainNotes: parsed.summary || null };
        } catch {
            return { meta: null, plainNotes: raw };
        }
    }
    return { meta: null, plainNotes: raw };
}

export interface LeadScanResult {
    scannedDms: number;
    scannedComments: number;
    leadsFound: number;
    leadsUpdated: number;
    platformsChecked: string[];
    errors: string[];
}

export interface CommentLeadInput {
    userId: string;
    projectId?: string | null;
    platform: string;
    commentId?: string | null;
    authorId?: string | null;
    authorHandle?: string | null;
    authorName?: string | null;
    authorProfileUrl?: string | null;
    postId?: string | null;
    postTitle?: string | null;
    postUrl?: string | null;
    text: string;
    ownUsernames?: string[];
}

export class LeadScannerService {
    /**
     * Evaluates a single inbound or scanned social comment/reply and upserts it into `Lead`
     * when email, phone, or buying-intent signals match, preserving already-converted leads.
     */
    static async captureCommentLeadIfSignal(input: CommentLeadInput): Promise<'created' | 'updated' | 'skipped'> {
        const text = String(input.text || '').trim();
        const signal = extractContactAndIntent(text);
        if (!signal.isLead) return 'skipped';

        const plat = String(input.platform || '').toLowerCase();
        if (!plat) return 'skipped';

        const authorHandle = String(input.authorHandle || input.authorName || input.authorId || '').trim();
        const authorName = String(input.authorName || authorHandle || 'Lead').trim();
        const ownSet = new Set((input.ownUsernames || []).map((u) => String(u || '').toLowerCase().replace(/^@/, '')).filter(Boolean));
        const normalizedHandle = authorHandle.toLowerCase().replace(/^@/, '');
        if (normalizedHandle && ownSet.has(normalizedHandle)) return 'skipped';

        const db = getDb();
        if (!db?.lead?.findFirst || !db?.lead?.create) return 'skipped';

        const profileUrl = buildPlatformProfileUrl(
            plat,
            input.authorHandle || input.authorId || '',
            input.authorProfileUrl,
        );
        const sourceTag = `social_comment:${plat}`;
        const orClauses: any[] = [];
        if (signal.email) orClauses.push({ email: signal.email });
        if (input.commentId) orClauses.push({ notes: { contains: String(input.commentId) } });
        if (authorHandle || authorName) {
            orClauses.push({ name: authorName, notes: { contains: authorHandle || authorName } });
        }

        const existingLead = orClauses.length > 0
            ? await db.lead.findFirst({
                  where: {
                      userId: input.userId,
                      ...(input.projectId ? { projectId: input.projectId } : {}),
                      source: sourceTag,
                      deletedAt: null,
                      OR: orClauses,
                  },
              })
            : null;

        const notes = encodeLeadNotes({
            projectId: input.projectId ?? null,
            platform: plat,
            handle: authorHandle,
            profileUrl,
            sourceKind: 'comment',
            sourcePostId: input.postId ?? null,
            sourcePostTitle: input.postTitle ?? null,
            sourcePostUrl: input.postUrl ?? null,
            sourceCommentId: input.commentId ? String(input.commentId) : null,
            snippet: text.slice(0, 300),
            summary: signal.intentMatched.length
                ? `Comment intent (${signal.intentMatched.join(', ')}): ${text.slice(0, 180)}`
                : text.slice(0, 220),
        });

        if (existingLead) {
            if (existingLead.status !== 'converted') {
                await db.lead.update({
                    where: { id: existingLead.id },
                    data: {
                        email: existingLead.email || signal.email,
                        phone: existingLead.phone || signal.phone,
                        leadScore: Math.max(Number(existingLead.leadScore || 0), signal.score),
                        notes,
                    },
                });
                return 'updated';
            }
            return 'skipped';
        }

        await db.lead.create({
            data: {
                userId: input.userId,
                projectId: input.projectId || null,
                name: authorName,
                email: signal.email,
                phone: signal.phone,
                source: sourceTag,
                status: 'new',
                leadScore: signal.score,
                notes,
            },
        });
        return 'created';
    }
    /**
     * Scans DMs and recent post/video comments across Instagram, Facebook, YouTube, and LinkedIn.
     * Safe & bounded: errors on one platform or video are recorded without aborting the entire scan.
     */
    static async scanProjectLeads(
        userId: string,
        opts: { projectId?: string; platform?: string; maxVideosPerPlatform?: number } = {},
    ): Promise<LeadScanResult> {
        requireUserId(userId);
        const db = getDb();
        const result: LeadScanResult = {
            scannedDms: 0,
            scannedComments: 0,
            leadsFound: 0,
            leadsUpdated: 0,
            platformsChecked: [],
            errors: [],
        };

        const platformFilter = opts.platform ? String(opts.platform).toLowerCase().trim() : undefined;
        const maxVideos = Math.max(1, Math.min(20, opts.maxVideosPerPlatform ?? 10));

        // 1. Scan DMs / socialConversation messages
        const convWhere: any = { userId };
        if (opts.projectId) convWhere.projectId = opts.projectId;
        if (platformFilter) convWhere.platform = platformFilter;

        const conversations = await db.socialConversation.findMany({
            where: convWhere,
            orderBy: { lastMessageAt: 'desc' },
            take: 150,
            include: {
                messages: {
                    where: { senderType: { not: 'agent' } },
                    orderBy: { createdAt: 'desc' },
                    take: 6,
                    select: { content: true, createdAt: true },
                },
            },
        });

        for (const conv of conversations) {
            result.scannedDms++;
            const combinedText = [
                conv.lastMessageSnippet || '',
                ...(conv.messages || []).map((m: any) => m.content || ''),
            ]
                .filter(Boolean)
                .join('\n');
            const signal = extractContactAndIntent(combinedText);
            if (!signal.isLead) continue;

            const currentStage = String(conv.leadStage || '').toLowerCase();
            if (currentStage === 'converted') continue;

            const prevQual = (conv.leadQualification && typeof conv.leadQualification === 'object' ? conv.leadQualification : {}) as Record<string, any>;
            const nextQual = {
                ...prevQual,
                ...(signal.email ? { email: signal.email } : {}),
                ...(signal.phone ? { phone: signal.phone } : {}),
                need: prevQual.need || (signal.intentMatched.length ? `Matched: ${signal.intentMatched.join(', ')}` : undefined),
                reason: prevQual.reason || combinedText.slice(0, 220),
                sourceKind: 'dm',
            };
            const nextStage = currentStage && currentStage !== 'new' ? currentStage : 'qualified';
            const nextScore = Math.max(Number(conv.leadScore || 0), signal.score);

            await db.socialConversation.update({
                where: { id: conv.id },
                data: {
                    leadStage: nextStage,
                    leadScore: nextScore,
                    leadQualification: nextQual,
                    leadQualifiedAt: conv.leadQualifiedAt || new Date(),
                },
            });
            result.leadsFound++;
        }

        // 2. Scan comments across connected accounts (Instagram, Facebook, YouTube, LinkedIn)
        const acctWhere: any = { userId, isActive: true };
        if (opts.projectId) acctWhere.projectId = opts.projectId;
        if (platformFilter) acctWhere.platform = platformFilter;
        const accounts = await db.socialAccount.findMany({
            where: acctWhere,
            select: { id: true, platform: true, username: true, projectId: true },
        });

        const platformSet = new Set<string>(accounts.map((a: any) => String(a.platform || '').toLowerCase()).filter(Boolean));
        result.platformsChecked = Array.from(platformSet);

        let PlatformVideosService: any = null;
        try {
            PlatformVideosService = require('../platform-team/platform-videos.service').PlatformVideosService;
        } catch (err: any) {
            result.errors.push(`Comment scanner unavailable: ${err?.message || err}`);
            return result;
        }

        const platformsToCheck = Array.from(platformSet).filter((p) => ['instagram', 'facebook', 'youtube', 'linkedin'].includes(p));
        for (const plat of platformsToCheck) {
            if (!opts.projectId) continue;
            try {
                const listed = await PlatformVideosService.listPlatformVideos(plat, { userId, projectId: opts.projectId });
                const videos: any[] = Array.isArray(listed?.videos) ? listed.videos : (Array.isArray(listed) ? listed : []);
                for (const video of videos.slice(0, maxVideos)) {
                    const videoId = String(video?.id || video?.platformMediaId || '').trim();
                    if (!videoId) continue;
                    try {
                        const commentsRes = await PlatformVideosService.getVideoComments(plat, videoId, {
                            userId,
                            projectId: opts.projectId,
                            socialAccountId: video?.socialAccountId || undefined,
                            postId: video?.postId || undefined,
                        });
                        const comments: any[] = Array.isArray(commentsRes?.comments) ? commentsRes.comments : [];
                        for (const c of comments) {
                            result.scannedComments++;
                            const text = String(c?.text || c?.message || '').trim();
                            const ownUsernames = accounts
                                .filter((a: any) => String(a.platform).toLowerCase() === plat)
                                .map((a: any) => String(a.username || '').toLowerCase().replace(/^@/, ''))
                                .filter(Boolean);
                            const outcome = await LeadScannerService.captureCommentLeadIfSignal({
                                userId,
                                projectId: opts.projectId || null,
                                platform: plat,
                                commentId: c?.id ? String(c.id) : null,
                                authorId: c?.authorId ? String(c.authorId) : null,
                                authorHandle: String(c?.authorUsername || c?.authorHandle || c?.authorName || c?.authorId || ''),
                                authorName: c?.authorName ? String(c.authorName) : null,
                                authorProfileUrl: c?.authorProfileUrl || c?.authorChannelUrl || null,
                                postId: video?.postId || null,
                                postTitle: video?.title || video?.caption?.slice(0, 80) || null,
                                postUrl: video?.permalink || video?.url || null,
                                text,
                                ownUsernames,
                            });
                            if (outcome === 'created') result.leadsFound++;
                            else if (outcome === 'updated') result.leadsUpdated++;
                        }
                    } catch (videoErr: any) {
                        result.errors.push(`${plat}/${videoId}: ${String(videoErr?.message || videoErr).slice(0, 120)}`);
                    }
                }
            } catch (platErr: any) {
                result.errors.push(`${plat}: ${String(platErr?.message || platErr).slice(0, 140)}`);
            }
        }

        if (result.leadsFound > 0) {
            await dispatchSocialNotification({
                userId,
                projectId: opts.projectId || null,
                type: 'lead_captured',
                title: result.leadsFound === 1 ? 'New lead captured' : `${result.leadsFound} new leads captured`,
                message: `Lead scanner discovered ${result.leadsFound} new buying-intent contact(s) across ${result.platformsChecked.join(', ') || 'your channels'}.`,
                route: '/inbox?tab=leads',
                link: '/inbox?tab=leads',
                dedupeKey: `lead_scan:${userId}:${opts.projectId || 'all'}`,
            }).catch(() => {});
        }

        return result;
    }

    /**
     * Bulk marks lead IDs (either `Lead.id` or `SocialConversation.id`) as converted or back to leads.
     */
    static async setLeadsStatus(
        userId: string,
        ids: string[],
        targetStatus: 'converted' | 'new',
    ): Promise<{ updated: number }> {
        requireUserId(userId);
        const cleanIds = Array.from(new Set((ids || []).map((id) => String(id || '').trim()).filter(Boolean)));
        if (!cleanIds.length) return { updated: 0 };

        const db = getDb();
        let updated = 0;

        // Update matching CRM Lead rows
        const leadRes = await db.lead.updateMany({
            where: { id: { in: cleanIds }, userId, deletedAt: null },
            data: { status: targetStatus },
        });
        updated += leadRes.count || 0;

        // Update matching SocialConversation rows (by id OR convertedLeadId)
        const convRes = await db.socialConversation.updateMany({
            where: {
                userId,
                OR: [{ id: { in: cleanIds } }, { convertedLeadId: { in: cleanIds } }],
            },
            data: {
                leadStage: targetStatus === 'converted' ? 'converted' : 'qualified',
            },
        });
        updated += convRes.count || 0;

        // Also update Lead rows linked via SocialConversation.convertedLeadId
        const convs = await db.socialConversation.findMany({
            where: { id: { in: cleanIds }, userId, convertedLeadId: { not: null } },
            select: { convertedLeadId: true },
        });
        const linkedLeadIds = convs.map((c: any) => c.convertedLeadId).filter(Boolean);
        if (linkedLeadIds.length) {
            const linkedRes = await db.lead.updateMany({
                where: { id: { in: linkedLeadIds }, userId, deletedAt: null },
                data: { status: targetStatus },
            });
            updated += linkedRes.count || 0;
        }

        return { updated };
    }
}
