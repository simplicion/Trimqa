import { getDb } from '../publishing/http';
import { getOrSetCacheJson } from '@workspace/db';
import { SocialDomainError, notFound, requireUserId } from '../tenant-scope';

export const MAX_ACTIVE_MILESTONES = 10;

export interface ProjectMilestoneDTO {
    id: string;
    projectId: string;
    title: string;
    targetCount: number;
    currentCount: number;
    unit: string;
    cadence: string | null;
    isPinned: boolean;
    completed: boolean;
    dueDate: string | null;
    createdAt: string;
}

interface ParsedMeta {
    kind?: string;
    targetCount?: number;
    currentCount?: number;
    unit?: string;
    cadence?: string | null;
    isPinned?: boolean;
    notes?: string | null;
}

function parseMeta(raw: unknown): ParsedMeta {
    if (typeof raw !== 'string' || !raw.trim().startsWith('{')) return {};
    try {
        const obj = JSON.parse(raw);
        return obj && typeof obj === 'object' ? obj : {};
    } catch {
        return {};
    }
}

function serializeMeta(meta: ParsedMeta): string {
    return JSON.stringify({
        kind: 'social_milestone',
        targetCount: Math.max(1, Math.round(Number(meta.targetCount) || 1)),
        currentCount: Math.max(0, Math.round(Number(meta.currentCount) || 0)),
        unit: String(meta.unit || 'videos').trim().slice(0, 32) || 'videos',
        cadence: meta.cadence ? String(meta.cadence).trim().slice(0, 80) : null,
        isPinned: Boolean(meta.isPinned),
        notes: meta.notes ? String(meta.notes).trim().slice(0, 300) : null,
    });
}

function normalizeUnitCountable(unit: string): boolean {
    const u = unit.toLowerCase();
    return u.includes('video') || u.includes('post') || u.includes('reel') || u.includes('short');
}

export class MilestoneService {
    private static async assertProject(userId: string, projectId: string) {
        const db = getDb() as any;
        const p = await db.project.findFirst({ where: { id: projectId, userId }, select: { id: true } });
        if (!p) throw notFound('Project');
    }

    private static async toDto(db: any, userId: string, row: any): Promise<ProjectMilestoneDTO> {
        const meta = parseMeta(row.description);
        const unit = meta.unit || 'videos';
        const targetCount = Math.max(1, Number(meta.targetCount) || 1);
        let currentCount = Math.max(0, Number(meta.currentCount) || 0);

        if (!row.completed && normalizeUnitCountable(unit) && db.socialPost?.count) {
            try {
                const livePosts = await db.socialPost.count({
                    where: {
                        userId,
                        projectId: row.projectId,
                        status: { in: ['published', 'scheduled'] },
                        createdAt: { gte: row.createdAt ? new Date(row.createdAt) : new Date(0) },
                    },
                });
                currentCount = Math.max(currentCount, Number(livePosts) || 0);
            } catch {
                // Keep stored currentCount if mock DB lacks aggregate
            }
        }

        return {
            id: row.id,
            projectId: row.projectId,
            title: String(row.title || 'Milestone'),
            targetCount,
            currentCount,
            unit,
            cadence: meta.cadence || null,
            isPinned: Boolean(meta.isPinned),
            completed: Boolean(row.completed),
            dueDate: row.dueDate ? new Date(row.dueDate).toISOString() : null,
            createdAt: row.createdAt ? new Date(row.createdAt).toISOString() : new Date().toISOString(),
        };
    }

    static async listMilestones(userId: string, projectId: string, opts: { includeCompleted?: boolean } = {}): Promise<ProjectMilestoneDTO[]> {
        requireUserId(userId);
        await this.assertProject(userId, projectId);
        const db = getDb() as any;
        return getOrSetCacheJson(
            `milestones:v1:${userId}:${projectId}:${opts.includeCompleted ? 'all' : 'open'}`,
            20,
            async () => {
                const rows = await db.milestone.findMany({
                    where: {
                        userId,
                        projectId,
                        ...(opts.includeCompleted ? {} : { completed: false }),
                    },
                    orderBy: [{ completed: 'asc' }, { order: 'asc' }, { createdAt: 'desc' }],
                    take: 30,
                });

                // Avoid N+1 socialPost.count() per milestone: compute earliest createdAt and share one batch check when only 1 distinct count window or run max 1 query across milestones using row dates
                const countableRows = rows.filter((r: any) => !r.completed && normalizeUnitCountable(parseMeta(r.description).unit || 'videos'));
                let sharedPostDates: Date[] | null = null;
                if (countableRows.length > 1 && typeof db.socialPost?.findMany === 'function') {
                    const earliest = countableRows.reduce((min: Date, r: any) => {
                        const d = r.createdAt ? new Date(r.createdAt) : new Date(0);
                        return d < min ? d : min;
                    }, new Date());
                    const postRows: Array<{ createdAt: Date }> = await db.socialPost
                        .findMany({
                            where: {
                                userId,
                                projectId,
                                status: { in: ['published', 'scheduled'] },
                                createdAt: { gte: earliest },
                            },
                            select: { createdAt: true },
                            take: 5000,
                        })
                        .catch(() => []);
                    sharedPostDates = postRows.map((p) => new Date(p.createdAt));
                }

                const out: ProjectMilestoneDTO[] = [];
                for (const r of rows) {
                    if (sharedPostDates !== null && !r.completed && normalizeUnitCountable(parseMeta(r.description).unit || 'videos')) {
                        const meta = parseMeta(r.description);
                        const sinceMs = r.createdAt ? new Date(r.createdAt).getTime() : 0;
                        const livePosts = sharedPostDates.filter((d) => d.getTime() >= sinceMs).length;
                        out.push({
                            id: r.id,
                            projectId: r.projectId,
                            title: String(r.title || 'Milestone'),
                            targetCount: Math.max(1, Number(meta.targetCount) || 1),
                            currentCount: Math.max(Number(meta.currentCount) || 0, livePosts),
                            unit: meta.unit || 'videos',
                            cadence: meta.cadence || null,
                            isPinned: Boolean(meta.isPinned),
                            completed: Boolean(r.completed),
                            dueDate: r.dueDate ? new Date(r.dueDate).toISOString() : null,
                            createdAt: r.createdAt ? new Date(r.createdAt).toISOString() : new Date().toISOString(),
                        });
                    } else {
                        out.push(await this.toDto(db, userId, r));
                    }
                }
                out.sort((a, b) => {
                    if (a.completed !== b.completed) return a.completed ? 1 : -1;
                    if (a.isPinned !== b.isPinned) return a.isPinned ? -1 : 1;
                    return 0;
                });
                return out;
            },
            { l1CapSec: 5 },
        );
    }

    static async createMilestone(
        userId: string,
        projectId: string,
        input: { title: string; targetCount?: number; currentCount?: number; unit?: string; cadence?: string | null; isPinned?: boolean; dueDate?: string | Date | null },
    ): Promise<ProjectMilestoneDTO> {
        requireUserId(userId);
        await this.assertProject(userId, projectId);
        const title = String(input?.title || '').trim().slice(0, 120);
        if (!title) throw new SocialDomainError('VALIDATION_FAILED', 400, 'Milestone title is required.');

        const db = getDb() as any;
        const activeCount = await db.milestone.count({
            where: { userId, projectId, completed: false },
        });
        if (activeCount >= MAX_ACTIVE_MILESTONES) {
            throw new SocialDomainError(
                'MILESTONE_LIMIT_REACHED',
                409,
                'Unable to add another active milestone right now. Complete or delete an existing milestone first.',
            );
        }

        const wantPinned = input.isPinned !== undefined ? Boolean(input.isPinned) : activeCount === 0;
        if (wantPinned) {
            await this.clearPinnedInProject(db, userId, projectId);
        }

        const due = input.dueDate ? new Date(input.dueDate) : null;
        const validDue = due && !Number.isNaN(due.getTime()) ? due : null;

        const row = await db.milestone.create({
            data: {
                userId,
                projectId,
                title,
                description: serializeMeta({
                    targetCount: input.targetCount ?? 30,
                    currentCount: input.currentCount ?? 0,
                    unit: input.unit ?? 'videos',
                    cadence: input.cadence ?? null,
                    isPinned: wantPinned,
                }),
                dueDate: validDue,
                completed: false,
                order: activeCount,
            },
        });
        return this.toDto(db, userId, row);
    }

    private static async clearPinnedInProject(db: any, userId: string, projectId: string, exceptId?: string) {
        try {
            const siblings = await db.milestone.findMany({
                where: { userId, projectId },
                select: { id: true, description: true },
            });
            for (const s of siblings) {
                if (exceptId && s.id === exceptId) continue;
                const meta = parseMeta(s.description);
                if (meta.isPinned) {
                    await db.milestone.update({
                        where: { id: s.id },
                        data: { description: serializeMeta({ ...meta, isPinned: false }) },
                    });
                }
            }
        } catch {
            // Non-critical if mock lacks findMany/update
        }
    }

    static async updateMilestone(
        userId: string,
        milestoneId: string,
        input: { title?: string; targetCount?: number; currentCount?: number; unit?: string; cadence?: string | null; isPinned?: boolean; completed?: boolean },
    ): Promise<ProjectMilestoneDTO> {
        requireUserId(userId);
        const db = getDb() as any;
        const existing = await db.milestone.findFirst({ where: { id: milestoneId, userId } });
        if (!existing) throw notFound('Milestone');

        const prev = parseMeta(existing.description);
        const nextCompleted = input.completed !== undefined ? Boolean(input.completed) : Boolean(existing.completed);

        if (existing.completed && !nextCompleted) {
            const activeCount = await db.milestone.count({
                where: { userId, projectId: existing.projectId, completed: false },
            });
            if (activeCount >= MAX_ACTIVE_MILESTONES) {
                throw new SocialDomainError('MILESTONE_LIMIT_REACHED', 409, 'Maximum active milestones reached. Delete an older milestone first.');
            }
        }

        const nextPinned = input.isPinned !== undefined ? Boolean(input.isPinned) : Boolean(prev.isPinned);
        if (nextPinned && !prev.isPinned) {
            await this.clearPinnedInProject(db, userId, existing.projectId, existing.id);
        }

        const updated = await db.milestone.update({
            where: { id: existing.id },
            data: {
                ...(input.title ? { title: String(input.title).trim().slice(0, 120) } : {}),
                description: serializeMeta({
                    targetCount: input.targetCount ?? prev.targetCount ?? 1,
                    currentCount: input.currentCount ?? prev.currentCount ?? 0,
                    unit: input.unit ?? prev.unit ?? 'videos',
                    cadence: input.cadence !== undefined ? input.cadence : prev.cadence,
                    isPinned: nextCompleted ? false : nextPinned,
                }),
                completed: nextCompleted,
                completedAt: nextCompleted ? new Date() : null,
            },
        });
        return this.toDto(db, userId, updated);
    }

    static async deleteMilestone(userId: string, milestoneId: string): Promise<{ deleted: true; id: string }> {
        requireUserId(userId);
        const db = getDb() as any;
        const existing = await db.milestone.findFirst({ where: { id: milestoneId, userId } });
        if (!existing) throw notFound('Milestone');
        await db.milestone.delete({ where: { id: existing.id } });
        return { deleted: true, id: existing.id };
    }
}
