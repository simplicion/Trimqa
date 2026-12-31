import { Request, Response } from 'express';
import { ContentCalendarService, PlanFeatureLockedError } from '@workspace/social-media';
import { resolveHttpProjectScope, sendRouteError, userOfRequest } from '../route-errors';
import { decrementCycleCounterOnFailure, getRequestEntitlements, incrementCycleCounter } from '../../../../middleware/plan-feature-guard';

// User = the authenticated user. The service scopes every lookup/write by (id, userId) and throws a
// typed 404 for ids of another user; unexpected errors become a generic 500 (see route-errors.ts).

const requireUser = (req: Request, res: Response): string | null => {
    const userId = userOfRequest(req);
    if (!userId) {
        res.status(401).json({ success: false, error: 'Authentication required' });
        return null;
    }
    return userId;
};

export const listCalendars = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const limit = parseInt(req.query.limit as string) || 50;
        const offset = parseInt(req.query.offset as string) || 0;
        const projectId = await resolveHttpProjectScope(req, userId, { requiredIfUserHasProjects: true });
        const calendars = await ContentCalendarService.listCalendars(limit, offset, userId, projectId ?? undefined);
        res.json({ calendars });
    } catch (err) { sendRouteError(res, err, 'content-calendar.list'); }
};

export const getCalendar = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const result = await ContentCalendarService.getCalendar(String(req.params.id), userId);
        res.json(result);
    } catch (err) { sendRouteError(res, err, 'content-calendar.get'); }
};

export const createCalendar = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const ent = await getRequestEntitlements(req);
        let reservedCalendarSlot = false;
        if (ent && ent.maxCalendarsPerMonth != null) {
            if (ent.usage.calendarsCreated >= ent.maxCalendarsPerMonth) {
                throw new PlanFeatureLockedError({
                    code: 'PLAN_QUOTA_EXCEEDED',
                    feature: 'autopilot',
                    currentPlanId: ent.planId,
                    requiredPlanId: 'creator_1000',
                    message: `Your ${ent.planName} plan includes ${ent.maxCalendarsPerMonth} Content Calendar per month. Upgrade to Creator (₹1,000/mo) for unlimited calendars.`,
                });
            }
            await incrementCycleCounter(userId, ent.cycleKey, ent.planId, 'calendarsCreated', ent.maxCalendarsPerMonth);
            reservedCalendarSlot = true;
        }
        try {
            const result = await ContentCalendarService.createCalendar(req.body, (req as any).user, userId);
            res.status(201).json(result);
        } catch (createErr) {
            if (reservedCalendarSlot && ent) {
                await decrementCycleCounterOnFailure(userId, ent.cycleKey, 'calendarsCreated');
            }
            throw createErr;
        }
    } catch (err) { sendRouteError(res, err, 'content-calendar.create'); }
};

export const updateCalendar = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const calendar = await ContentCalendarService.updateCalendar(String(req.params.id), req.body, userId);
        res.json({ calendar });
    } catch (err) { sendRouteError(res, err, 'content-calendar.update'); }
};

export const deleteCalendar = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const result = await ContentCalendarService.deleteCalendar(String(req.params.id), userId);
        res.json(result);
    } catch (err) { sendRouteError(res, err, 'content-calendar.delete'); }
};

export const getCalendarPieces = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const pieces = await ContentCalendarService.getCalendarPieces(String(req.params.id), userId);
        res.json({ pieces });
    } catch (err) { sendRouteError(res, err, 'content-calendar.pieces'); }
};

export const updateCalendarPiece = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const piece = await ContentCalendarService.updateCalendarPiece(String(req.params.pieceId), req.body, userId, String(req.params.id));
        res.json({ piece });
    } catch (err) { sendRouteError(res, err, 'content-calendar.update-piece'); }
};

export const createCalendarPiece = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const piece = await ContentCalendarService.createCalendarPiece(String(req.params.id), req.body, userId);
        res.status(201).json({ piece });
    } catch (err) { sendRouteError(res, err, 'content-calendar.create-piece'); }
};

export const deleteCalendarPiece = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const result = await ContentCalendarService.deleteCalendarPiece(String(req.params.id), String(req.params.pieceId), userId);
        res.json(result);
    } catch (err) { sendRouteError(res, err, 'content-calendar.delete-piece'); }
};

export const bulkDeleteCalendarPieces = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const rawIds = Array.isArray(req.body?.pieceIds) ? req.body.pieceIds : [];
        const result = await ContentCalendarService.bulkDeleteCalendarPieces(
            String(req.params.id),
            rawIds.map((v: unknown) => String(v ?? '')),
            userId,
        );
        res.json(result);
    } catch (err) { sendRouteError(res, err, 'content-calendar.bulk-delete-pieces'); }
};

export const getProjectCalendarSlots = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const result = await ContentCalendarService.getProjectCalendarSlots(String(req.params.projectId), userId);
        res.json({ success: true, ...result });
    } catch (err) { sendRouteError(res, err, 'content-calendar.slots'); }
};

export const assignProjectPieces = async (req: Request, res: Response) => {
    const userId = requireUser(req, res);
    if (!userId) return;
    try {
        const result = await ContentCalendarService.assignProjectPieces(String(req.params.projectId), req.body || {}, userId);
        res.status(201).json({ success: true, ...result });
    } catch (err) { sendRouteError(res, err, 'content-calendar.assign'); }
};
