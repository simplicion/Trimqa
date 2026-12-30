import { prisma, requestContext, getOrSetCacheJson } from '@workspace/db';
import { aiContentService, expandAutopilotFields } from '@workspace/ai';
import { SocialProjectService } from './social-project.service';
import { getDb } from './publishing/http';
import { assertOwnedProjectId, notFound, pieceScope, requireUserId } from './tenant-scope';

const tenantOf = (userId?: string) => requireUserId(userId || (requestContext.getStore()?.userId as string | undefined));

const IMMUTABLE_FIELDS = ['id', '_id', 'userId', 'companyId', 'company', 'createdAt', 'updatedAt'];

export class ContentCalendarService {
    private static async ownedCalendar(id: string, userId: string) {
        const calendar = await getDb().contentCalendar.findFirst({ where: { id, userId } });
        if (!calendar) throw notFound('Calendar');
        return calendar;
    }

    private static async assertOwnedProject(projectId: string, userId: string) {
        await assertOwnedProjectId(getDb(), userId, projectId);
    }

    static async listCalendars(limit: number = 10, offset: number = 0, explicitUserId?: string, projectId?: string) {
        const userId = tenantOf(explicitUserId);
        const safeLimit = Math.min(Math.max(1, Number(limit) || 10), 100);
        const safeOffset = Math.max(0, Number(offset) || 0);
        const cleanProjectId = typeof projectId === 'string' && projectId.trim() ? projectId.trim() : undefined;
        if (cleanProjectId) {
            await this.assertOwnedProject(cleanProjectId, userId);
        }
        const where: any = { userId };
        if (cleanProjectId) where.projectId = cleanProjectId;
        const calendars: any[] = await getDb().contentCalendar.findMany({
            where,
            orderBy: { createdAt: 'desc' },
            skip: safeOffset,
            take: safeLimit
        });

        const mappedCalendars = calendars.map(c => {
            let meta = c.metadata || {};
            if (typeof meta === 'string') {
                try { meta = JSON.parse(meta); } catch(e) { meta = {}; }
            }
            return {
                platforms: [],
                contentPillars: [],
                ...c,
                ...(typeof meta === 'object' ? meta : {}),
                _id: c.id
            };
        });

        return mappedCalendars;
    }

    static async getCalendar(id: string, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        const calendar = await this.ownedCalendar(id, userId);

        const pieces: any[] = await getDb().calendarContentPiece.findMany({
            where: { calendarId: calendar.id },
            orderBy: { dateScheduled: 'asc' },
            take: 200
        });

        let meta = calendar.metadata || {};
        if (typeof meta === 'string') {
            try { meta = JSON.parse(meta); } catch(e) { meta = {}; }
        }
        const mappedCalendar = { 
            platforms: [], 
            contentPillars: [], 
            ...calendar, 
            ...(typeof meta === 'object' ? meta : {}), 
            _id: calendar.id 
        };
        const mappedPieces = pieces.map(p => {
            let tags: any[] = [];
            if (p.hashtagsResearched) {
                if (typeof p.hashtagsResearched === 'string') {
                    try { tags = JSON.parse(p.hashtagsResearched); } catch(e) { tags = p.hashtagsResearched.split(',').map(s=>s.trim()); }
                } else if (Array.isArray(p.hashtagsResearched)) {
                    tags = p.hashtagsResearched;
                }
            }
            return expandAutopilotFields({
                ...p,
                _id: p.id,
                hashtags: tags,
                engagementTarget: {
                    estimatedImpressions: p.engagementTargetEstimatedImpressions || 0,
                    estimatedEngagementPercent: p.engagementTargetEstimatedEngagementPercent || 0
                }
            });
        });

        return { calendar: mappedCalendar, pieces: mappedPieces };
    }

    static async createCalendar(body: any, user: any, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId || user?.id);

        if (body.projectId) {
            await this.assertOwnedProject(String(body.projectId), userId);
            const existingCals: any[] = await getDb().contentCalendar.findMany({
                where: { userId, projectId: String(body.projectId) },
            });
            const conflict = existingCals.find((c: any) => {
                let meta: any = c.metadata;
                if (typeof meta === 'string') { try { meta = JSON.parse(meta); } catch { meta = {}; } }
                return meta?.kind !== 'trend_lab' && c.name !== 'Trend Lab' && c.status !== 'failed';
            });
            if (conflict) {
                const err: any = new Error('Each project supports one content calendar. Extend or delete the existing calendar instead.');
                err.code = 'CALENDAR_ALREADY_EXISTS';
                err.statusCode = 409;
                throw err;
            }
        }

        let brandConsciousness = body.brandConsciousness;
        if (body.projectId && !brandConsciousness) {
            try {
                brandConsciousness = await SocialProjectService.getProjectBrandConsciousness(body.projectId, userId);
            } catch (e) {
                console.warn('[ContentCalendarService] Failed to load brand consciousness:', e);
            }
        }

        const enrichedBody = {
            ...body,
            brandConsciousness: brandConsciousness || body.brandConsciousness,
            brandVoice: brandConsciousness?.tone || body.brandVoice || body.brand_voice,
            contentPillars: brandConsciousness?.contentPillars || body.contentPillars || body.content_pillars
        };

        const aiResponse = await aiContentService.generateContentCalendar(enrichedBody, userId);

        if (!aiResponse.success) {
            const err: any = new Error(aiResponse.error || 'AI generation failed');
            err.code = (aiResponse as any).code || 'AI_PROVIDER_ERROR';
            err.statusCode = (aiResponse as any).statusCode || 502;
            throw err;
        }

        const generatedPieces = aiResponse.data;
        const meta: any = aiResponse.meta || {};

        const calendar = await prisma.contentCalendar.create({ data: {
            userId,
            name: body.name || `${body.brandName || body.brand_name || brandConsciousness?.brandTagline || 'Brand'} Content Calendar`,
            startDate: body.startDate ? new Date(body.startDate) : new Date(),
            contentPillars: enrichedBody.contentPillars || [],
            tone: enrichedBody.brandVoice || 'Professional',
            engagementGoal: body.engagementGoal || body.engagement_goal || 'Growth',
            hashtagStrategy: body.hashtagStrategy || body.hashtag_strategy || 'Mixed',
            competitors: body.competitors || [],
            status: 'active',
            totalPieces: generatedPieces.length,
            reelsCount: generatedPieces.filter((p: any) => ['reel', 'video', 'tiktok', 'short'].includes(p.contentType?.toLowerCase())).length,
            postsCount: generatedPieces.filter((p: any) => ['post', 'image', 'text'].includes(p.contentType?.toLowerCase())).length,
            carouselsCount: generatedPieces.filter((p: any) => p.contentType?.toLowerCase() === 'carousel').length,
            metadata: { 
                aiProviderUsed: meta.provider,
                userId,
                projectId: body.projectId || null,
                brandName: body.brandName || body.brand_name || 'Brand',
                brandConsciousness: brandConsciousness || null,
                industry: body.industry || 'General',
                subdomain: body.subdomain || 'creator',
                targetAudience: body.targetAudience || body.target_audience || 'General Audience',
                platforms: body.platforms || [],
                calendarDuration: body.durationWords || body.calendar_duration || '1 month',
                frequency: body.frequency || 'Weekly',
                timezone: body.timezone || 'UTC'
            }
        } });

        if (body.projectId) {
            await getDb().contentCalendar.update({
                where: { id: calendar.id, userId },
                data: { projectId: String(body.projectId) }
            });
        }

        const piecesToInsert = generatedPieces.map((piece: any, index: number) => {
            const et = piece.engagementTarget || {};
            return {
                calendarId: calendar.id,
                userId,
                dateScheduled: piece.dateScheduled ? new Date(piece.dateScheduled) : new Date(),
                platform: piece.platform || 'General',
                contentType: piece.contentType || 'Post',
                pillar: piece.pillar || 'General',
                headline: piece.headline || '',
                adCopyFull: piece.adCopyFull || '',
                videoScriptOrHooks: typeof piece.videoScriptOrHooks === 'object' ? JSON.stringify(piece.videoScriptOrHooks) : String(piece.videoScriptOrHooks || ''),
                visualAssetsBrief: typeof piece.visualAssetsBrief === 'object' ? JSON.stringify(piece.visualAssetsBrief) : String(piece.visualAssetsBrief || ''),
                hashtagsResearched: piece.hashtags ? (Array.isArray(piece.hashtags) ? piece.hashtags.join(', ') : String(piece.hashtags)) : (piece.hashtagsResearched || ''),
                callToAction: piece.callToAction || '',
                engagementTargetEstimatedImpressions: et.estimatedImpressions ? String(et.estimatedImpressions) : '',
                engagementTargetEstimatedEngagementPercent: et.estimatedEngagementPercent ? parseFloat(et.estimatedEngagementPercent) || 0 : 0,
                engagementTargetEstimatedShares: et.estimatedShares ? String(et.estimatedShares) : '',
                weekNumber: Math.floor(index / 7) + 1,
                viralScore: 5
            };
        });

        if (piecesToInsert.length > 0) {
            await prisma.calendarContentPiece.createMany({
                data: piecesToInsert
            });
        }

        return {
            status: 'success',
            calendar_id: calendar.id,
            message: 'Calendar generated successfully',
            total_pieces: piecesToInsert.length,
            preview_url: `/dashboard/content-calendar/${calendar.id}`
        };
    }

    static async updateCalendar(id: string, body: any, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        const updateData = { ...body };
        for (const f of IMMUTABLE_FIELDS) delete updateData[f];
        if (updateData.projectId) await this.assertOwnedProject(String(updateData.projectId), userId);

        await this.ownedCalendar(id, userId);
        const calendar = await getDb().contentCalendar.update({
            where: { id, userId },
            data: updateData
        });
        return { ...calendar, _id: calendar.id };
    }

    static async deleteCalendar(id: string, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        await this.ownedCalendar(id, userId);
        await getDb().calendarContentPiece.deleteMany({ where: { calendarId: id } });
        const { count } = await getDb().contentCalendar.deleteMany({ where: { id, userId } });
        if (!count) throw notFound('Calendar');
        return { success: true, message: 'Calendar deleted successfully' };
    }

    static async getCalendarPieces(calendarId: string, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        await this.ownedCalendar(calendarId, userId);
        const pieces: any[] = await getDb().calendarContentPiece.findMany({ 
            where: { calendarId }, 
            orderBy: { dateScheduled: 'asc' },
            take: 200
        });
        
        const mappedPieces = pieces.map(p => {
            let tags: any[] = [];
            if (p.hashtagsResearched) {
                if (typeof p.hashtagsResearched === 'string') {
                    try { tags = JSON.parse(p.hashtagsResearched); } catch(e) { tags = p.hashtagsResearched.split(',').map(s=>s.trim()); }
                } else if (Array.isArray(p.hashtagsResearched)) {
                    tags = p.hashtagsResearched;
                }
            }
            return expandAutopilotFields({
                ...p,
                _id: p.id,
                hashtags: tags,
                engagementTarget: {
                    estimatedImpressions: p.engagementTargetEstimatedImpressions || 0,
                    estimatedEngagementPercent: p.engagementTargetEstimatedEngagementPercent || 0
                }
            });
        });
        return mappedPieces;
    }

    static async updateCalendarPiece(pieceId: string, body: any, explicitUserId?: string, calendarId?: string) {
        const userId = tenantOf(explicitUserId);
        const updateData = { ...body };
        for (const f of [...IMMUTABLE_FIELDS, 'calendarId', 'calendar']) delete updateData[f];

        if (updateData.hashtags !== undefined) {
            updateData.hashtagsResearched = JSON.stringify(updateData.hashtags);
            delete updateData.hashtags;
        }

        if (updateData.engagementTarget) {
            updateData.engagementTargetEstimatedImpressions = parseInt(updateData.engagementTarget.estimatedImpressions) || 0;
            updateData.engagementTargetEstimatedEngagementPercent = parseFloat(updateData.engagementTarget.estimatedEngagementPercent) || 0;
            delete updateData.engagementTarget;
        }

        if (updateData.dateScheduled) {
            updateData.dateScheduled = new Date(updateData.dateScheduled);
        }

        const scope: any = pieceScope(pieceId, userId);
        if (calendarId) scope.calendarId = calendarId;
        if (!(await getDb().calendarContentPiece.findFirst({ where: scope, select: { id: true } }))) throw notFound('Calendar piece');
        const piece = await getDb().calendarContentPiece.update({ where: scope, data: updateData });
        if (piece?.calendarId) {
            await getDb().contentCalendar.updateMany({ where: { id: piece.calendarId, userId }, data: { updatedAt: new Date() } }).catch(() => {});
        }

        let tags: any[] = [];
        if (piece.hashtagsResearched) {
            if (typeof piece.hashtagsResearched === 'string') {
                try { tags = JSON.parse(piece.hashtagsResearched); } catch(e) { tags = piece.hashtagsResearched.split(',').map(s=>s.trim()); }
            } else if (Array.isArray(piece.hashtagsResearched)) {
                tags = piece.hashtagsResearched;
            }
        }
        
        const mappedPiece = expandAutopilotFields({
            ...piece,
            _id: piece.id,
            hashtags: tags,
            engagementTarget: {
                estimatedImpressions: piece.engagementTargetEstimatedImpressions || 0,
                estimatedEngagementPercent: piece.engagementTargetEstimatedEngagementPercent || 0
            }
        });

        await this.recalculateCalendarCounts(piece.calendarId);
        return mappedPiece;
    }

    static async recalculateCalendarCounts(calendarId: string) {
        const db = getDb();
        const rows: any[] = await db.calendarContentPiece
            .findMany({
                where: { calendarId },
                select: { contentType: true },
            })
            .catch(() => []);
        const norm = (v: unknown) => String(v || '').toLowerCase().trim();
        const reelsCount = rows.filter((p) => ['reel', 'video', 'tiktok', 'short'].some((k) => norm(p.contentType).includes(k))).length;
        const carouselsCount = rows.filter((p) => norm(p.contentType).includes('carousel') || norm(p.contentType) === 'slides').length;
        const postsCount = rows.length - reelsCount - carouselsCount;
        await db.contentCalendar
            .update({
                where: { id: calendarId },
                data: {
                    totalPieces: rows.length,
                    reelsCount,
                    postsCount,
                    carouselsCount,
                    updatedAt: new Date(),
                },
            })
            .catch(() => {});
    }

    static async createCalendarPiece(calendarId: string, body: any, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        const calendar = await this.ownedCalendar(calendarId, userId);
        const db = getDb();

        const rawType = String(body.contentType || 'Text Post').trim();
        const tagsStr = Array.isArray(body.hashtags)
            ? body.hashtags.join(', ')
            : String(body.hashtags || body.hashtagsResearched || '');
        const dateVal = body.dateScheduled ? new Date(body.dateScheduled) : new Date();
        const start = calendar.startDate ? new Date(calendar.startDate) : dateVal;
        const weekNumber = Math.max(
            1,
            Number(body.weekNumber) || Math.floor(Math.max(0, dateVal.getTime() - start.getTime()) / (7 * 86_400_000)) + 1
        );

        const created = await db.calendarContentPiece.create({
            data: {
                calendarId: calendar.id,
                userId,
                dateScheduled: dateVal,
                platform: String(body.platform || 'Multi').trim() || 'Multi',
                contentType: rawType || 'Text Post',
                pillar: String(body.pillar || 'General').trim() || 'General',
                headline: String(body.headline || '').trim(),
                adCopyFull: String(body.adCopyFull || '').trim(),
                videoScriptOrHooks:
                    typeof body.videoScriptOrHooks === 'object'
                        ? JSON.stringify(body.videoScriptOrHooks)
                        : String(body.videoScriptOrHooks || ''),
                visualAssetsBrief:
                    typeof body.visualAssetsBrief === 'object'
                        ? JSON.stringify(body.visualAssetsBrief)
                        : String(body.visualAssetsBrief || ''),
                hashtagsResearched: tagsStr,
                callToAction: String(body.callToAction || '').trim(),
                postingTimeTz: String(body.postingTimeTz || '').trim(),
                notes: String(body.notes || '').trim(),
                status: String(body.status || 'ready').trim() || 'ready',
                weekNumber,
                viralScore: Number(body.viralScore || 5),
            },
        });

        await this.recalculateCalendarCounts(calendar.id);
        return expandAutopilotFields({
            ...created,
            _id: created.id,
            hashtags: tagsStr
                ? tagsStr.split(',').map((s: string) => s.trim()).filter(Boolean)
                : [],
            engagementTarget: {
                estimatedImpressions: created.engagementTargetEstimatedImpressions || 0,
                estimatedEngagementPercent: created.engagementTargetEstimatedEngagementPercent || 0,
            },
        });
    }

    static async deleteCalendarPiece(calendarId: string, pieceId: string, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        await this.ownedCalendar(calendarId, userId);
        const db = getDb();
        const scope: any = { ...pieceScope(pieceId, userId), calendarId };
        const existing = await db.calendarContentPiece.findFirst({ where: scope, select: { id: true } });
        if (!existing) throw notFound('Calendar piece');

        // Reconcile pending automation work: cancel active render jobs and un-published scheduled posts for this piece.
        if (db.videoRenderJob?.updateMany) {
            await db.videoRenderJob
                .updateMany({
                    where: {
                        userId,
                        calendarPieceId: existing.id,
                        status: { in: ['QUEUED', 'PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'] },
                    },
                    data: { status: 'CANCELLED', progressMessage: 'Calendar piece deleted by user.', completedAt: new Date() },
                })
                .catch(() => null);
        }
        if (db.socialPost?.deleteMany) {
            await db.socialPost
                .deleteMany({
                    where: {
                        userId,
                        calendarPieceId: existing.id,
                        status: { in: ['draft', 'scheduled', 'approved'] },
                    },
                })
                .catch(() => null);
        }

        if (db.videoCalendarAutomation?.deleteMany) {
            await db.videoCalendarAutomation
                .deleteMany({
                    where: {
                        userId,
                        calendarPieceId: existing.id,
                    },
                })
                .catch(() => null);
        }

        await db.calendarContentPiece.delete({ where: { id: existing.id } });
        await this.recalculateCalendarCounts(calendarId);
        return { deleted: true, id: existing.id };
    }

    static async bulkDeleteCalendarPieces(calendarId: string, pieceIds: string[], explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        await this.ownedCalendar(calendarId, userId);
        const ids = Array.from(new Set(pieceIds.map((id) => String(id || '').trim()).filter(Boolean)));
        if (ids.length === 0) return { deletedCount: 0, deletedIds: [] as string[] };

        const db = getDb();
        const existingRows: Array<{ id: string }> = await db.calendarContentPiece.findMany({
            where: { id: { in: ids }, userId, calendarId },
            select: { id: true },
        });
        const ownedIds = existingRows.map((r) => r.id);
        if (ownedIds.length === 0) return { deletedCount: 0, deletedIds: [] as string[] };

        if (db.videoRenderJob?.updateMany) {
            await db.videoRenderJob
                .updateMany({
                    where: {
                        userId,
                        calendarPieceId: { in: ownedIds },
                        status: { in: ['QUEUED', 'PREPARING_SANDBOX', 'PLANNING', 'GENERATING_SCENES', 'RENDERING', 'UPLOADING'] },
                    },
                    data: { status: 'CANCELLED', progressMessage: 'Calendar pieces deleted by user.', completedAt: new Date() },
                })
                .catch(() => null);
        }
        if (db.socialPost?.deleteMany) {
            await db.socialPost
                .deleteMany({
                    where: {
                        userId,
                        calendarPieceId: { in: ownedIds },
                        status: { in: ['draft', 'scheduled', 'approved'] },
                    },
                })
                .catch(() => null);
        }
        if (db.videoCalendarAutomation?.deleteMany) {
            await db.videoCalendarAutomation
                .deleteMany({
                    where: {
                        userId,
                        calendarPieceId: { in: ownedIds },
                    },
                })
                .catch(() => null);
        }

        await db.calendarContentPiece.deleteMany({
            where: { id: { in: ownedIds }, userId, calendarId },
        });
        await this.recalculateCalendarCounts(calendarId);
        return { deletedCount: ownedIds.length, deletedIds: ownedIds };
    }

    /**
     * Unified Master Project Calendar view: presents ONE timeline per Project backed by the primary calendar
     * (and any Trend Lab batches), with collision detection when multiple pieces land on the same day & platform.
     */
    static async getMasterCalendar(projectId: string, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        await this.assertOwnedProject(String(projectId), userId);
        const db = getDb();

        const calendars: any[] = await db.contentCalendar.findMany({
            where: { userId, projectId: String(projectId) },
            orderBy: { createdAt: 'desc' },
        });

        const parsedCalendars = calendars.map((c: any) => {
            let meta = c.metadata || {};
            if (typeof meta === 'string') {
                try { meta = JSON.parse(meta); } catch { meta = {}; }
            }
            return { ...c, metadata: meta, _id: c.id };
        });

        const primaryCalendar =
            parsedCalendars.find((c: any) => c.metadata?.kind !== 'trend_lab' && c.name !== 'Trend Lab' && c.status !== 'failed') ||
            parsedCalendars[0] ||
            null;

        const calendarIds = parsedCalendars.map((c: any) => c.id);
        const rawPieces: any[] = calendarIds.length
            ? await db.calendarContentPiece.findMany({
                  where: { calendarId: { in: calendarIds }, userId },
                  orderBy: { dateScheduled: 'asc' },
                  take: 500,
              })
            : [];

        const calById = new Map<string, any>(parsedCalendars.map((c: any) => [String(c.id), c]));
        const slotKeys = new Map<string, number>();
        for (const p of rawPieces) {
            if (!p.dateScheduled) continue;
            const day = new Date(p.dateScheduled).toISOString().slice(0, 10);
            const plat = String(p.platform || 'multi').toLowerCase().trim();
            const key = `${day}::${plat}`;
            slotKeys.set(key, (slotKeys.get(key) || 0) + 1);
        }

        const pieces = rawPieces.map((p: any) => {
            const parent = calById.get(String(p.calendarId));
            const day = p.dateScheduled ? new Date(p.dateScheduled).toISOString().slice(0, 10) : null;
            const plat = String(p.platform || 'multi').toLowerCase().trim();
            const slotCollision = Boolean(day && (slotKeys.get(`${day}::${plat}`) || 0) > 1);

            let tags: any[] = [];
            if (p.hashtagsResearched) {
                if (typeof p.hashtagsResearched === 'string') {
                    try { tags = JSON.parse(p.hashtagsResearched); } catch { tags = p.hashtagsResearched.split(',').map((s: string) => s.trim()); }
                } else if (Array.isArray(p.hashtagsResearched)) {
                    tags = p.hashtagsResearched;
                }
            }

            return expandAutopilotFields({
                ...p,
                _id: p.id,
                campaignId: p.calendarId,
                campaignName: parent?.name || 'Content Calendar',
                campaignKind: parent?.metadata?.kind || 'primary',
                slotCollision,
                hashtags: tags,
                engagementTarget: {
                    estimatedImpressions: p.engagementTargetEstimatedImpressions || 0,
                    estimatedEngagementPercent: p.engagementTargetEstimatedEngagementPercent || 0,
                },
            });
        });

        return {
            projectId: String(projectId),
            primaryCalendar,
            campaigns: parsedCalendars.map((c: any) => ({
                id: c.id,
                name: c.name,
                kind: c.metadata?.kind || 'primary',
                status: c.status,
                totalPieces: c.totalPieces,
                startDate: c.startDate,
                endDate: c.endDate,
            })),
            pieces,
            totalPieces: pieces.length,
        };
    }

    /**
     * Resolves or creates the project's primary Content Calendar, returning a date occupancy map
     * (`YYYY-MM-DD -> pieceCount`) and `suggestedNextEmptyStart` (e.g. next month if current is scheduled).
     */
    static async getProjectCalendarSlots(projectId: string, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        await this.assertOwnedProject(String(projectId), userId);
        const db = getDb();

        const calendars: any[] = await db.contentCalendar.findMany({
            where: { userId, projectId: String(projectId) },
            orderBy: { createdAt: 'desc' },
        });
        const activeCals = calendars.filter((c: any) => c.status !== 'failed');
        const primary =
            activeCals.find((c: any) => c?.metadata?.kind !== 'trend_lab' && c.name !== 'Trend Lab') ||
            activeCals[0] ||
            null;
        const calendarIds = activeCals.map((c: any) => c.id);

        const existingPieces: any[] = calendarIds.length
            ? await db.calendarContentPiece.findMany({
                  where: { calendarId: { in: calendarIds }, userId, dateScheduled: { not: null } },
                  select: { dateScheduled: true },
                  take: 600,
              })
            : [];

        const occupiedDates: Record<string, number> = {};
        let maxDateMs = 0;
        for (const p of existingPieces) {
            if (!p.dateScheduled) continue;
            const d = new Date(p.dateScheduled);
            if (Number.isNaN(d.getTime())) continue;
            const ymd = d.toISOString().slice(0, 10);
            occupiedDates[ymd] = (occupiedDates[ymd] || 0) + 1;
            if (d.getTime() > maxDateMs) maxDateMs = d.getTime();
        }

        const now = new Date();
        const tomorrow = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1));
        let cursor = tomorrow;
        if (maxDateMs >= tomorrow.getTime()) {
            const maxD = new Date(maxDateMs);
            cursor = new Date(Date.UTC(maxD.getUTCFullYear(), maxD.getUTCMonth(), maxD.getUTCDate() + 1));
        }
        // Guarantee the suggested start day itself is unoccupied.
        for (let guard = 0; guard < 120; guard++) {
            const key = cursor.toISOString().slice(0, 10);
            if (!occupiedDates[key]) break;
            cursor = new Date(cursor.getTime() + 86_400_000);
        }

        return {
            calendarId: primary?.id || null,
            calendarName: primary?.name || null,
            occupiedDates,
            suggestedNextEmptyStart: cursor.toISOString().slice(0, 10),
        };
    }

    /**
     * Assigns 1 piece (onto a specific date) or a batch of N pieces (starting at `startDate`,
     * optionally skipping already-occupied calendar dates) into the project's primary Content Calendar.
     */
    static async assignProjectPieces(projectId: string, body: any, explicitUserId?: string) {
        const userId = tenantOf(explicitUserId);
        const pid = String(projectId || '').trim();
        await this.assertOwnedProject(pid, userId);
        const db = getDb();

        const rawPieces = Array.isArray(body?.pieces) ? body.pieces : body?.piece ? [body.piece] : [];
        if (!rawPieces.length) throw new Error('At least one piece is required to assign to calendar');
        if (rawPieces.length > 60) throw new Error('Assign at most 60 pieces at once');

        const skipOccupied = body?.skipOccupiedDates !== false;
        const calendars: any[] = await db.contentCalendar.findMany({
            where: { userId, projectId: pid },
            orderBy: { createdAt: 'desc' },
        });
        let primary =
            calendars.find((c: any) => c.status !== 'failed' && c?.metadata?.kind !== 'trend_lab' && c.name !== 'Trend Lab') ||
            calendars.find((c: any) => c.status !== 'failed') ||
            null;

        const parseDayUtc = (raw: unknown): Date => {
            if (typeof raw === 'string' && raw.trim()) {
                const parsed = new Date(raw.trim().length <= 10 ? `${raw.trim()}T10:00:00.000Z` : raw.trim());
                if (!Number.isNaN(parsed.getTime())) {
                    return new Date(Date.UTC(parsed.getUTCFullYear(), parsed.getUTCMonth(), parsed.getUTCDate(), 10, 0, 0));
                }
            }
            const now = new Date();
            return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1, 10, 0, 0));
        };

        const batchStart = parseDayUtc(body?.startDate || rawPieces[0]?.dateScheduled);
        if (!primary) {
            const proj = await db.project.findFirst({ where: { id: pid, userId }, select: { name: true } });
            const endD = new Date(batchStart.getTime() + Math.max(29, rawPieces.length) * 86_400_000);
            primary = await db.contentCalendar.create({
                data: {
                    userId,
                    projectId: pid,
                    name: `${String(proj?.name || 'Content').trim()} Master Calendar`,
                    description: 'Unified project content calendar',
                    status: 'active',
                    startDate: batchStart,
                    endDate: endD,
                    totalDays: Math.max(1, rawPieces.length),
                    metadata: { kind: 'primary' },
                },
            });
        }

        const occupiedSet = new Set<string>();
        if (skipOccupied) {
            const allCalIds = calendars.filter((c: any) => c.status !== 'failed').map((c: any) => c.id);
            if (!allCalIds.includes(primary.id)) allCalIds.push(primary.id);
            const existing: any[] = await db.calendarContentPiece.findMany({
                where: { calendarId: { in: allCalIds }, userId, dateScheduled: { not: null } },
                select: { dateScheduled: true },
                take: 600,
            });
            for (const row of existing) {
                if (row.dateScheduled) occupiedSet.add(new Date(row.dateScheduled).toISOString().slice(0, 10));
            }
        }

        const calStart = primary.startDate ? new Date(primary.startDate) : batchStart;
        let cursor = new Date(batchStart.getTime());
        const createdPieces: any[] = [];
        const assignedDates: string[] = [];

        for (let i = 0; i < rawPieces.length; i++) {
            const p = rawPieces[i] || {};
            let scheduledDate: Date;
            if (rawPieces.length === 1 && p.dateScheduled) {
                scheduledDate = parseDayUtc(p.dateScheduled);
            } else {
                const offset = typeof p.dayOffset === 'number' && !skipOccupied ? Math.max(0, Math.round(p.dayOffset)) : null;
                if (offset !== null) {
                    scheduledDate = new Date(batchStart.getTime() + offset * 86_400_000);
                } else {
                    if (i > 0) cursor = new Date(cursor.getTime() + 86_400_000);
                    let guard = 0;
                    while (skipOccupied && occupiedSet.has(cursor.toISOString().slice(0, 10)) && guard < 180) {
                        cursor = new Date(cursor.getTime() + 86_400_000);
                        guard++;
                    }
                    scheduledDate = new Date(cursor.getTime());
                }
            }

            const dayKey = scheduledDate.toISOString().slice(0, 10);
            occupiedSet.add(dayKey);
            assignedDates.push(dayKey);

            const tagsStr = Array.isArray(p.hashtags)
                ? p.hashtags.map((s: unknown) => String(s ?? '').trim()).filter(Boolean).join(', ')
                : String(p.hashtags || p.hashtagsResearched || '');
            const weekNumber = Math.max(
                1,
                Math.floor(Math.max(0, scheduledDate.getTime() - calStart.getTime()) / (7 * 86_400_000)) + 1,
            );
            const rawType = String(p.contentType || 'Text Post').trim();

            const created = await db.calendarContentPiece.create({
                data: {
                    calendarId: primary.id,
                    userId,
                    dateScheduled: scheduledDate,
                    platform: String(p.platform || 'instagram').trim() || 'instagram',
                    contentType: rawType,
                    pillar: String(p.pillar || 'Content Studio').trim() || 'Content Studio',
                    headline: String(p.headline || 'Untitled Post').trim().slice(0, 200),
                    adCopyFull: String(p.adCopyFull || p.caption || '').trim(),
                    videoScriptOrHooks:
                        typeof p.videoScriptOrHooks === 'object' && p.videoScriptOrHooks !== null
                            ? JSON.stringify(p.videoScriptOrHooks)
                            : String(p.videoScriptOrHooks || ''),
                    visualAssetsBrief:
                        typeof p.visualAssetsBrief === 'object' && p.visualAssetsBrief !== null
                            ? JSON.stringify(p.visualAssetsBrief)
                            : String(p.visualAssetsBrief || ''),
                    hashtagsResearched: tagsStr,
                    callToAction: String(p.callToAction || p.cta || '').trim(),
                    postingTimeTz: String(p.postingTimeTz || '10:00 AM').trim(),
                    notes: String(p.notes || '').trim(),
                    status: 'ready',
                    weekNumber,
                    viralScore: Number(p.viralScore || p.hookScore || 7),
                },
            });

            createdPieces.push(
                expandAutopilotFields({
                    ...created,
                    _id: created.id,
                    hashtags: tagsStr ? tagsStr.split(',').map((s: string) => s.trim()).filter(Boolean) : [],
                    engagementTarget: {
                        estimatedImpressions: created.engagementTargetEstimatedImpressions || 0,
                        estimatedEngagementPercent: created.engagementTargetEstimatedEngagementPercent || 0,
                    },
                }),
            );
        }

        await this.recalculateCalendarCounts(primary.id);
        await db.contentCalendar.updateMany({ where: { id: primary.id, userId }, data: { updatedAt: new Date() } }).catch(() => {});

        return {
            calendarId: primary.id,
            assignedCount: createdPieces.length,
            assignedDates,
            pieces: createdPieces,
        };
    }
}
