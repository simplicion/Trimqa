import { Router, Response } from 'express';
import multer from 'multer';
import { AuthenticatedRequest } from '../../../middleware/auth';
import { requirePlanFeature } from '../../../middleware/plan-feature-guard';
import { translateCaptionsHandler } from '../media-editor/caption-translation';
import {
    CaptionEditorError,
    extractAudioFromOwnedClip,
    prepareCaptionEditorAudioBuffer,
    prepareCaptionEditorClip,
} from './caption-editor.service';

const audioOnlyUpload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: 25 * 1024 * 1024 },
}).single('audio');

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

/**
 * Primary Caption Editor AI STT route: uploads ONLY 1-3 MB extracted audio from the user's phone
 * (zero video upload to cloud or R2) with 24h Redis SHA-256 caching.
 */
router.post(
    '/prepare-audio',
    requirePlanFeature('shorts_caption_editing'),
    audioOnlyUpload,
    async (req: AuthenticatedRequest, res: Response) => {
        try {
            requireUser(req);
            const file = (req as any).file;
            if (!file?.buffer) {
                throw new CaptionEditorError(400, 'AUDIO_REQUIRED', 'Upload extracted audio file as multipart field "audio".');
            }
            const b = req.body || {};
            const result = await prepareCaptionEditorAudioBuffer({
                audioBuffer: file.buffer,
                filename: String(file.originalname || 'audio.m4a'),
                mimeType: String(file.mimetype || 'audio/mp4'),
                durationMs: b.durationMs != null ? Number(b.durationMs) : 0,
                language: b.language,
                scriptMode: b.scriptMode,
                cleanVoiceNoise: b.cleanVoiceNoise !== 'false' && b.cleanVoiceNoise !== false,
                punctuation: b.punctuation !== 'false' && b.punctuation !== false,
                titleCase: b.titleCase === 'true' || b.titleCase === true,
                showCurseWords: b.showCurseWords !== 'false' && b.showCurseWords !== false,
                maxWordsPerSegment: b.maxWordsPerSegment != null ? Number(b.maxWordsPerSegment) : 4,
            });
            return res.status(200).json({ success: true, ...result });
        } catch (err) {
            return handleError(res, err);
        }
    }
);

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
    async (_req: AuthenticatedRequest, res: Response) => {
        return res.status(410).json({
            success: false,
            error: 'CAPTION_EDITOR_ON_DEVICE_ONLY',
            message: 'Shorts Caption Editor renders directly on your device with zero cloud upload or render queue.',
        });
    }
);

export default router;
