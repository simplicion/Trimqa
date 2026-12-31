import { Router, Request, Response } from 'express';
import { BrandVoiceService, generateContentIdeas, generateFromIdentity, SocialInsightsError } from '@workspace/social-media';
import { requirePlanFeature } from '../../../../middleware/plan-feature-guard';

const router = Router();

// Get Brand Voice Profile for a Project
router.get('/:projectId', async (req: Request, res: Response) => {
    try {
        const profile = await BrandVoiceService.getBrandVoice(String(req.params.projectId));
        res.json({ success: true, profile });
    } catch (error: any) {
        res.status(error?.message === 'Project not found' ? 404 : 400).json({ success: false, error: error.message });
    }
});

// Upsert Brand Voice Profile for a Project
router.post('/:projectId', async (req: Request, res: Response) => {
    try {
        const profile = await BrandVoiceService.upsertBrandVoice(String(req.params.projectId), req.body);
        res.json({ success: true, profile });
    } catch (error: any) {
        res.status(error?.message === 'Project not found' ? 404 : 400).json({ success: false, error: error.message });
    }
});

// Content ideas grounded in the project's saved brand voice, from the workspace's configured AI provider
router.post('/:projectId/ideas', async (req: Request, res: Response) => {
    try {
        const userId = (req as any).user?.id;
        const ideas = await generateContentIdeas({ projectId: String(req.params.projectId), userId, count: req.body?.count });
        res.json({ success: true, ideas });
    } catch (error: any) {
        if (error instanceof SocialInsightsError) {
            return res.status(error.status).json({ success: false, error: error.code, message: error.message });
        }
        console.error('[BrandVoice] idea generation failed:', error?.message);
        res.status(500).json({ success: false, error: 'IDEAS_FAILED', message: 'Could not generate ideas.' });
    }
});

// Guided "Generate from Identity": single deliverable (video script / carousel / text) or 7-30 day calendar plan
router.post('/:projectId/generate', requirePlanFeature('trend_generate_identity'), async (req: Request, res: Response) => {
    try {
        const userId = (req as any).user?.id;
        const data = await generateFromIdentity({
            projectId: String(req.params.projectId),
            userId,
            body: req.body || {},
        });
        res.json({ success: true, data });
    } catch (error: any) {
        if (error instanceof SocialInsightsError) {
            return res.status(error.status).json({ success: false, code: error.code, error: error.code, message: error.message });
        }
        console.error('[BrandVoice] guided identity generate failed:', error?.message);
        res.status(500).json({ success: false, code: 'GENERATE_FAILED', error: error?.message || 'Could not generate from identity.' });
    }
});

export default router;
