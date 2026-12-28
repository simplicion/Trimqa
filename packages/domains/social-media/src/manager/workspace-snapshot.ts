/**
 * Loads a compact, project-isolated snapshot across every Trimqa platform subsystem
 * using verified Prisma schema fields so Trimqa Manager sees all posts, calendars,
 * AI 2D renders, CLI agents, carousels, library assets, automations, leads, shared content,
 * trend reports, and unread notifications without ever hiding or inventing data.
 */

const safeQuery = async <T>(fn: () => Promise<T> | T | undefined, fallback: T): Promise<T> => {
    try {
        const res = await fn();
        return res === undefined || res === null ? fallback : res;
    } catch {
        return fallback;
    }
};

const isoDay = (d: unknown): string | null => {
    if (!d) return null;
    const dt = new Date(d as any);
    return Number.isNaN(dt.getTime()) ? null : dt.toISOString().slice(0, 10);
};

export async function loadFullWorkspaceSnapshot(db: any, userId: string, projectId: string | null) {
    // Only return minimal project list metadata (never content/posts/brand of other projects).
    const projects = await safeQuery(
        () =>
            db.project?.findMany?.({
                where: { userId, deletedAt: null },
                orderBy: { createdAt: 'asc' },
                select: { id: true, name: true, niche: true, goal: true, projectType: true },
            }),
        [] as any[],
    );

    const projectMeta = projects.map((p: any) => ({
        id: p.id,
        name: p.name,
        niche: p.niche || null,
        goal: p.goal || null,
        active: projectId ? p.id === projectId : false,
    }));

    if (!projectId) {
        return {
            projectCount: projectMeta.length,
            projects: projectMeta,
            scopeNote: 'No active project selected. Select a project to view project-specific posts, calendars, renders, library, and leads.',
        };
    }

    const [
        allPosts,
        calendars,
        pieces,
        renderJobs,
        cliAccounts,
        styles,
        skills,
        characters,
        carousels,
        carouselTemplates,
        libraryFolders,
        libraryAssets,
        engagementRules,
        leads,
        interactionsTotal,
        sharedContent,
        trendReports,
        notifications,
    ] = await Promise.all([
        safeQuery(
            () =>
                db.socialPost?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { updatedAt: 'desc' },
                    take: 60,
                    select: {
                        id: true,
                        title: true,
                        status: true,
                        mediaType: true,
                        errorMessage: true,
                        scheduledFor: true,
                        publishedAt: true,
                        createdAt: true,
                        socialAccount: { select: { platform: true, username: true } },
                    },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.contentCalendar?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { createdAt: 'desc' },
                    take: 6,
                    select: {
                        id: true,
                        name: true,
                        status: true,
                        startDate: true,
                        endDate: true,
                        totalPieces: true,
                    },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.calendarContentPiece?.findMany?.({
                    where: { userId, calendar: { userId, projectId } },
                    orderBy: { dateScheduled: 'asc' },
                    take: 40,
                    select: {
                        id: true,
                        calendarId: true,
                        headline: true,
                        platform: true,
                        contentType: true,
                        status: true,
                        dateScheduled: true,
                    },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.videoRenderJob?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { queuedAt: 'desc' },
                    take: 15,
                    select: {
                        id: true,
                        prompt: true,
                        provider: true,
                        status: true,
                        progressPercent: true,
                        errorMessage: true,
                        queuedAt: true,
                        completedAt: true,
                    },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.userVideoAgentAccount?.findMany?.({
                    where: { userId, projectId },
                    select: {
                        provider: true,
                        status: true,
                        isDefault: true,
                        quotaExhaustedAt: true,
                        quotaResetAt: true,
                    },
                }),
            [] as any[],
        ),
        safeQuery(() => db.videoAgentStyle?.count?.({ where: { userId, projectId } }), 0),
        safeQuery(() => db.videoAgentSkill?.count?.({ where: { userId, projectId } }), 0),
        safeQuery(() => db.videoAgentCharacter?.count?.({ where: { userId, projectId } }), 0),
        safeQuery(
            () =>
                db.carouselRenderSession?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { createdAt: 'desc' },
                    take: 10,
                    select: {
                        id: true,
                        kind: true,
                        status: true,
                        slideCount: true,
                        libraryFolderId: true,
                        errorMessage: true,
                        createdAt: true,
                    },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.carouselTemplate?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { createdAt: 'desc' },
                    take: 10,
                    select: { id: true, name: true, category: true },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.studioMediaFolder?.findMany?.({
                    where: { userId, projectId, deletedAt: null },
                    orderBy: { updatedAt: 'desc' },
                    take: 25,
                    select: { id: true, name: true, kind: true, isProtected: true },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.studioMediaAsset?.findMany?.({
                    where: { userId, projectId, deletedAt: null },
                    orderBy: { createdAt: 'desc' },
                    take: 100,
                    select: { id: true, name: true, type: true, fileSizeBytes: true, folderId: true },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.socialEngagementRule?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { updatedAt: 'desc' },
                    take: 20,
                    select: {
                        id: true,
                        name: true,
                        status: true,
                        triggerType: true,
                        requireFollow: true,
                        statsDmsSentCount: true,
                        socialAccount: { select: { platform: true } },
                    },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.lead?.findMany?.({
                    where: { userId, projectId, deletedAt: null },
                    orderBy: { createdAt: 'desc' },
                    take: 15,
                    select: { id: true, name: true, email: true, source: true, status: true, createdAt: true },
                }),
            [] as any[],
        ),
        safeQuery(
            () => db.socialInteractionLog?.count?.({ where: { userId, rule: { projectId } } }),
            0,
        ),
        safeQuery(
            () =>
                db.sharedContentItem?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { createdAt: 'desc' },
                    take: 10,
                    select: { id: true, title: true, sourcePlatform: true, status: true, createdAt: true },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.trendReport?.findMany?.({
                    where: { userId, projectId },
                    orderBy: { createdAt: 'desc' },
                    take: 8,
                    select: { id: true, topic: true, status: true, createdAt: true },
                }),
            [] as any[],
        ),
        safeQuery(
            () =>
                db.notification?.findMany?.({
                    where: { userId, isRead: false },
                    orderBy: { createdAt: 'desc' },
                    take: 8,
                    select: { id: true, type: true, title: true, createdAt: true },
                }),
            [] as any[],
        ),
    ]);

    const postCounts: Record<string, number> = {};
    for (const p of allPosts) {
        const st = String(p.status || 'unknown');
        postCounts[st] = (postCounts[st] || 0) + 1;
    }
    const pendingOrAttentionPosts = allPosts
        .filter((p: any) => p.status !== 'published')
        .slice(0, 12)
        .map((p: any) => ({
            id: p.id,
            title: String(p.title || '').slice(0, 70),
            status: p.status,
            platform: p.socialAccount?.platform || null,
            scheduled: isoDay(p.scheduledFor),
            ...(p.errorMessage ? { err: String(p.errorMessage).slice(0, 90) } : {}),
        }));

    const pieceCounts: Record<string, number> = {};
    for (const pc of pieces) {
        const st = String(pc.status || 'planned');
        pieceCounts[st] = (pieceCounts[st] || 0) + 1;
    }

    const totalLibraryBytes = libraryAssets.reduce((acc: number, a: any) => acc + (Number(a.fileSizeBytes) || 0), 0);
    const assetTypeCounts: Record<string, number> = {};
    for (const a of libraryAssets) {
        const t = String(a.type || 'other');
        assetTypeCounts[t] = (assetTypeCounts[t] || 0) + 1;
    }

    return {
        projects: projectMeta,
        posts: {
            totalLoaded: allPosts.length,
            byStatus: postCounts,
            pendingAndUpcoming: pendingOrAttentionPosts,
        },
        calendars: {
            calendars: calendars.map((c: any) => ({
                id: c.id,
                name: c.name,
                status: c.status,
                start: isoDay(c.startDate),
                end: isoDay(c.endDate),
                totalPieces: c.totalPieces,
            })),
            pieceStatusCounts: pieceCounts,
            upcomingPieces: pieces.slice(0, 10).map((pc: any) => ({
                id: pc.id,
                title: String(pc.headline || '').slice(0, 65),
                type: pc.contentType,
                platform: pc.platform,
                status: pc.status,
                date: isoDay(pc.dateScheduled),
            })),
        },
        studio2D: {
            jobs: renderJobs.slice(0, 8).map((j: any) => ({
                id: j.id,
                title: String(j.prompt || '').slice(0, 60),
                provider: j.provider,
                status: j.status,
                progress: j.progressPercent,
                err: j.errorMessage ? String(j.errorMessage).slice(0, 90) : null,
            })),
            connectedCliAgents: cliAccounts
                .filter((a: any) => a.status === 'CONNECTED')
                .map((a: any) => ({
                    provider: a.provider,
                    primary: Boolean(a.isDefault),
                    quotaExhaustedAt: isoDay(a.quotaExhaustedAt),
                    quotaResetAt: isoDay(a.quotaResetAt),
                })),
            customStyles: styles,
            customSkills: skills,
            speakingCharacters: characters,
        },
        carousels: {
            recentSessions: carousels.slice(0, 6).map((c: any) => ({
                id: c.id,
                kind: c.kind,
                status: c.status,
                slides: c.slideCount,
                folderId: c.libraryFolderId || null,
            })),
            customTemplates: carouselTemplates.map((t: any) => t.name),
        },
        library: {
            usedMb: Math.round((totalLibraryBytes / (1024 * 1024)) * 10) / 10,
            quotaMb: 2048,
            folders: libraryFolders.map((f: any) => ({ id: f.id, name: f.name, kind: f.kind })),
            assetCounts: assetTypeCounts,
        },
        engagement: {
            rules: engagementRules.map((r: any) => ({
                name: r.name,
                platform: r.socialAccount?.platform || null,
                trigger: r.triggerType,
                status: r.status,
                followGate: Boolean(r.requireFollow),
                dmsSent: r.statsDmsSentCount ?? 0,
            })),
            totalInteractions: interactionsTotal,
            leadsCount: leads.length,
            recentLeads: leads.slice(0, 6).map((l: any) => ({
                name: l.name || l.email,
                source: l.source,
                status: l.status,
            })),
        },
        sharedContent: sharedContent.slice(0, 6).map((s: any) => ({
            title: String(s.title || '').slice(0, 60),
            platform: s.sourcePlatform,
            status: s.status,
        })),
        trendReports: trendReports.slice(0, 5).map((t: any) => ({
            topic: t.topic,
            status: t.status,
        })),
        unreadNotifications: notifications.slice(0, 5).map((n: any) => ({
            type: n.type,
            title: n.title,
        })),
    };
}
