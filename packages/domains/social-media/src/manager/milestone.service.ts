import { getDb } from '../publishing/http';
import { SocialDomainError, notFound, requireCompanyId } from '../tenant-scope';

export const MAX_ACTIVE_MILESTONES = 3;

export interface ProjectMilestoneDTO {
    id: string;
    projectId: string;
    title: string;
    targetCount: number;
    currentCount: number;
    unit: string;
    cadence: string | null;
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
        notes: meta.notes ? String(meta.notes).trim().slice(0, 300) : null,
    });
}

function normalizeUnitCountable(unit: string): boolean {
    const u = unit.toLowerCase();
    return u.includes('video') || u.includes('post') || u.includes('reel') || u.includes('short');
}

export class MilestoneService {
    private static async assertProject(companyId: string, projectId: string) {
        const db = getDb() as any;
        const p = await db.project.findFirst({ where: { id: projectId, companyId }, select: { id: true } });
        if (!p) throw notFound('Project');
    }

    private static async toDto(db: any, companyId: string, row: any): Promise<ProjectMilestoneDTO> {
        const meta = parseMeta(row.description);
        const unit = meta.unit || 'videos';
        const targetCount = Math.max(1, Number(meta.targetCount) || 1);
        let currentCount = Math.max(0, Number(meta.currentCount) || 0);

        if (!row.completed && normalizeUnitCountable(unit) && db.socialPost?.count) {
            try {
                const livePosts = await db.socialPost.count({
                    where: {
                        companyId,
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
            completed: Boolean(row.completed),
            dueDate: row.dueDate ? new Date(row.dueDate).toISOString() : null,
            createdAt: row.createdAt ? new Date(row.createdAt).toISOString() : new Date().toISOString(),
        };
    }

    static async listMilestones(companyId: string, projectId: string, opts: { includeCompleted?: boolean } = {}): Promise<ProjectMilestoneDTO[]> {
        requireCompanyId(companyId);
        await this.assertProject(companyId, projectId);
        const db = getDb() as any;
        const rows = await db.milestone.findMany({
            where: {
                companyId,
                projectId,
                ...(opts.includeCompleted ? {} : { completed: false }),
            },
            orderBy: [{ completed: 'asc' }, { order: 'asc' }, { createdAt: 'desc' }],
            take: 20,
        });
        const out: ProjectMilestoneDTO[] = [];
        for (const r of rows) out.push(await this.toDto(db, companyId, r));
        return out;
    }

    static async createMilestone(
        companyId: string,
        projectId: string,
        input: { title: string; targetCount?: number; currentCount?: number; unit?: string; cadence?: string | null; dueDate?: string | Date | null },
    ): Promise<ProjectMilestoneDTO> {
        requireCompanyId(companyId);
        await this.assertProject(companyId, projectId);
        const title = String(input?.title || '').trim().slice(0, 120);
        if (!title) throw new SocialDomainError('VALIDATION_FAILED', 400, 'Milestone title is required.');

        const db = getDb() as any;
        const activeCount = await db.milestone.count({
            where: { companyId, projectId, completed: false },
        });
        if (activeCount >= MAX_ACTIVE_MILESTONES) {
            throw new SocialDomainError(
                'MILESTONE_LIMIT_REACHED',
                409,
                `You already have ${MAX_ACTIVE_MILESTONES} active milestones. Complete or remove an existing milestone before adding more.`,
            );
        }

        const due = input.dueDate ? new Date(input.dueDate) : null;
        const validDue = due && !Number.isNaN(due.getTime()) ? due : null;

        const row = await db.milestone.create({
            data: {
                companyId,
                projectId,
                title,
                description: serializeMeta({
                    targetCount: input.targetCount ?? 30,
                    currentCount: input.currentCount ?? 0,
                    unit: input.unit ?? 'videos',
                    cadence: input.cadence ?? null,
                }),
                dueDate: validDue,
                completed: false,
                order: activeCount,
            },
        });
        return this.toDto(db, companyId, row);
    }

    static async updateMilestone(
        companyId: string,
        milestoneId: string,
        input: { title?: string; targetCount?: number; currentCount?: number; unit?: string; cadence?: string | null; completed?: boolean },
    ): Promise<ProjectMilestoneDTO> {
        requireCompanyId(companyId);
        const db = getDb() as any;
        const existing = await db.milestone.findFirst({ where: { id: milestoneId, companyId } });
        if (!existing) throw notFound('Milestone');

        const prev = parseMeta(existing.description);
        const nextCompleted = input.completed !== undefined ? Boolean(input.completed) : Boolean(existing.completed);

        if (existing.completed && !nextCompleted) {
            const activeCount = await db.milestone.count({
                where: { companyId, projectId: existing.projectId, completed: false },
            });
            if (activeCount >= MAX_ACTIVE_MILESTONES) {
                throw new SocialDomainError('MILESTONE_LIMIT_REACHED', 409, `Maximum ${MAX_ACTIVE_MILESTONES} active milestones allowed.`);
            }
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
                }),
                completed: nextCompleted,
                completedAt: nextCompleted ? new Date() : null,
            },
        });
        return this.toDto(db, companyId, updated);
    }

    static async deleteMilestone(companyId: string, milestoneId: string): Promise<{ deleted: true; id: string }> {
        requireCompanyId(companyId);
        const db = getDb() as any;
        const existing = await db.milestone.findFirst({ where: { id: milestoneId, companyId } });
        if (!existing) throw notFound('Milestone');
        await db.milestone.delete({ where: { id: existing.id } });
        return { deleted: true, id: existing.id };
    }
}
