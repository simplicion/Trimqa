import { Router, Response } from 'express';
import { AuthenticatedRequest } from '../../../middleware/auth';
import {
    releaseVideoRenderQuotaOnSetupFailure,
    requirePlanFeature,
    reserveVideoRenderQuota,
} from '../../../middleware/plan-feature-guard';
import { translateCaptionsHandler } from '../media-editor/caption-translation';
import {
    CaptionEditorError,
    createCaptionEditorRenderJob,
    extractAudioFromOwnedClip,
    prepareCaptionEditorClip,
    validateCaptionEditorRenderBody,
} from './caption-editor.service';

const router: Router = Router();

function requireUser(req: AuthenticatedRequest): string {
    const uid = req.user?.id;
    if (!uid) {
        throw new CaptionEditorError(401, 'UNAUTHORIZED', 'Authentication required.');
    }
    return uid;
}

function handleError(res: Response, err: any) {
    if (err instanceof CaptionEditorError) {
        return res.status(err.statusCode).json({
            success: false,
            error: err.code,
            message: err.message,
            ...(err.details || {}),
        });
    }
    if (typeof err?.statusCode === 'number') {
        return res.status(err.statusCode).json({
            success: false,
            error: err.code || 'CAPTION_EDITOR_ERROR',
            message: err.message || 'Caption editor request failed.',
        });
    }
    console.error('[caption-editor] unhandled error:', err);
    return res.status(500).json({
        success: false,
        error: 'CAPTION_EDITOR_INTERNAL_ERROR',
        message: 'Could not process your caption editor request. Please retry.',
    });
}

router.post(
    '/prepare',
    requirePlanFeature('shorts_caption_editing'),
    async (req: AuthenticatedRequest, res: Response) => {
        try {
            const userId = requireUser(req);
            const {
                r2Key,
                key,
                url,
                language,
                scriptMode,
                cleanVoiceNoise,
                punctuation,
                titleCase,
                showCurseWords,
                maxWordsPerSegment,
            } = req.body || {};
            const target = String(r2Key || key || url || '').trim();
            if (!target) {
                throw new CaptionEditorError(400, 'MEDIA_KEY_REQUIRED', 'Attach a video clip first.');
            }
            const result = await prepareCaptionEditorClip({
                userId,
                r2Key: target,
                language,
                scriptMode,
                cleanVoiceNoise,
                punctuation,
                titleCase,
                showCurseWords,
                maxWordsPerSegment,
            });
            return res.status(200).json({ success: true, ...result });
        } catch (err) {
            return handleError(res, err);
        }
    }
);

router.post(
    '/extract-audio',
    requirePlanFeature('shorts_caption_editing'),
    async (req: AuthenticatedRequest, res: Response) => {
        try {
            const userId = requireUser(req);
            const { r2Key, key, url, format = 'mp3', masterAudio = true } = req.body || {};
            const target = String(r2Key || key || url || '').trim();
            if (!target) {
                throw new CaptionEditorError(400, 'MEDIA_KEY_REQUIRED', 'Video R2 key is required.');
            }
            const fmt = String(format).toLowerCase().trim();
            if (fmt !== 'mp3' && fmt !== 'wav' && fmt !== 'm4a') {
                throw new CaptionEditorError(400, 'UNSUPPORTED_AUDIO_FORMAT', 'Audio format must be mp3, wav, or m4a.');
            }
            const out = await extractAudioFromOwnedClip({
                userId,
                r2Key: target,
                format: fmt,
                masterAudio: masterAudio !== false,
            });
            return res.status(200).json({ success: true, ...out });
        } catch (err) {
            return handleError(res, err);
        }
    }
);

router.post(
    '/translate',
    requirePlanFeature('shorts_caption_editing'),
    async (req: AuthenticatedRequest, res: Response) => {
        const b = req.body && typeof req.body === 'object' ? { ...req.body } : {};
        if (!Array.isArray(b.captions) && Array.isArray(b.segments)) {
            b.captions = b.segments;
        }
        const rawScript = String(b.script || b.scriptMode || 'native').toLowerCase().trim();
        b.script = rawScript === 'latin' || rawScript === 'roman' || rawScript === 'roman_only' ? 'roman' : 'native';
        req.body = b;

        const origJson = res.json.bind(res);
        res.json = ((payload: any) => {
            if (payload && typeof payload === 'object' && payload.data?.captions && !payload.segments) {
                return origJson({ ...payload, segments: payload.data.captions });
            }
            return origJson(payload);
        }) as any;
        return translateCaptionsHandler(req as any, res);
    }
);

router.post(
    '/render',
    requirePlanFeature('shorts_caption_editing'),
    async (req: AuthenticatedRequest, res: Response) => {
        let reservation: { reserved: boolean; cycleKey: string } | null = null;
        try {
            const userId = requireUser(req);
            const projectId = typeof req.body?.projectId === 'string' ? req.body.projectId.trim() || null : null;
            const validated = await validateCaptionEditorRenderBody(userId, req.body);

            reservation = await reserveVideoRenderQuota(req, {
                is3d: false,
                durationSec: validated.durationSec,
            });

            const job = await createCaptionEditorRenderJob({
                userId,
                projectId,
                payload: validated,
            });
            return res.status(201).json({ success: true, job });
        } catch (err) {
            if (reservation?.reserved && req.user?.id) {
                await releaseVideoRenderQuotaOnSetupFailure(req.user.id, reservation.cycleKey).catch(() => {});
            }
            return handleError(res, err);
        }
    }
);

export default router;
