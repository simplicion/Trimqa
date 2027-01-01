import assert from 'node:assert/strict';
import { test } from 'node:test';
import { CAPTION_TEMPLATES } from '@workspace/video-contracts';
import {
    CaptionEditorError,
    alignWordsToSpeechIslands,
    groupWordsIntoCaptionSegments,
    isOwnedCaptionMediaKey,
    parseSilenceDetectLog,
    prepareCaptionEditorAudioBuffer,
    sanitizeColorGrade,
    validateCaptionEditorRenderBody,
} from './caption-editor.service';

test('isOwnedCaptionMediaKey enforces per-user R2 ownership and blocks traversal/foreign keys', () => {
    assert.equal(
        isOwnedCaptionMediaKey('u1', 'library-media/u1/asset1/clip.mp4'),
        'library-media/u1/asset1/clip.mp4'
    );
    assert.equal(
        isOwnedCaptionMediaKey('u1', 'https://cdn.180workspace.com/video-agent-uploads/u1/raw.mp4'),
        'video-agent-uploads/u1/raw.mp4'
    );
    assert.throws(
        () => isOwnedCaptionMediaKey('u1', 'library-media/u2/other.mp4'),
        (err: any) => err instanceof CaptionEditorError && err.statusCode === 403
    );
    assert.throws(
        () => isOwnedCaptionMediaKey('u1', 'video-agent-uploads/u1/../u2/secret.mp4'),
        (err: any) => err instanceof CaptionEditorError && err.statusCode === 403
    );
});

test('sanitizeColorGrade keeps 17 supported sliders and strips removed HSL/FX keys', () => {
    const cleaned = sanitizeColorGrade({
        brightness: 0.25,
        contrast: 0.4,
        exposure: -0.1,
        saturation: 1.5,
        sharpness: 0.3,
        preset: 'crisp_tech',
        hsl: { red: { h: 12, s: 20, l: -5 } },
        curves: [0, 0.5, 1],
        lensEffects: ['VHS'],
    });
    assert.equal(cleaned.brightness, 0.25);
    assert.equal(cleaned.preset, 'crisp_tech');
    assert.equal('hsl' in cleaned, false);
    assert.equal('curves' in cleaned, false);
    assert.equal('lensEffects' in cleaned, false);
});

test('parseSilenceDetectLog extracts silence intervals accurately', () => {
    const log = [
        '[silencedetect @ 0x1] silence_start: 1.250',
        '[silencedetect @ 0x1] silence_end: 2.100 | silence_duration: 0.850',
        '[silencedetect @ 0x1] silence_start: 5.500',
    ].join('\n');
    const silences = parseSilenceDetectLog(log, 6500);
    assert.equal(silences.length, 2);
    assert.deepEqual(silences[0], { startMs: 1250, endMs: 2100, durationMs: 850 });
    assert.deepEqual(silences[1], { startMs: 5500, endMs: 6500, durationMs: 1000 });
});

test('groupWordsIntoCaptionSegments splits on pauses, punctuation, and speaker changes', () => {
    const segs = groupWordsIntoCaptionSegments(
        [
            { text: 'Hello', startMs: 0, endMs: 250, speaker: 'S1' },
            { text: 'world!', startMs: 260, endMs: 520, speaker: 'S1' },
            { text: 'Welcome', startMs: 600, endMs: 900, speaker: 'S2' },
            { text: 'back.', startMs: 1900, endMs: 2200, speaker: 'S2' },
        ],
        4
    );
    assert.equal(segs.length, 3);
    assert.equal(segs[0].text, 'Hello world!');
    assert.equal(segs[1].text, 'Welcome');
    assert.equal(segs[2].text, 'back.');
});

test('validateCaptionEditorRenderBody validates 52 templates, sandbox toggles, overlays, and rejects bad assets', async () => {
    assert.equal(CAPTION_TEMPLATES.length >= 52, true);
    const tpl = CAPTION_TEMPLATES[51];

    const out = await validateCaptionEditorRenderBody('user_42', {
        clips: [
            {
                key: 'library-media/user_42/c1/clip1.mp4',
                filename: 'clip1.mp4',
                mimeType: 'video/mp4',
                trimStartMs: 500,
                trimEndMs: 8500,
                speed: 1.25,
                flipH: true,
                transition: 'dissolve',
            },
        ],
        auto: {
            autoCutSilences: true,
            stabilizeVideo: true,
            cleanVoiceNoise: true,
            levelVolume: true,
            enhanceVideoQuality: true,
            autoCaptions: true,
        },
        captionTemplateId: tpl.id,
        colorGrade: { brightness: 0.15, contrast: 0.2, hsl: { cyan: { s: 10 } } },
        audioEqPreset: 'voice_clarity',
        exportMode: 'green_screen',
        extractAudioFormat: 'mp3',
        textOverlays: [{ text: 'STOP SCROLLING', expandToFullVideo: true, y: 0.15 }],
        mediaOverlays: [{ key: 'library-media/user_42/img1/broll.png', layout: 'split_top_bottom', startMs: 1000, endMs: 4000 }],
    });

    assert.equal(out.captionEditorSpec.captionTemplateId, tpl.id);
    assert.equal(out.captionEditorSpec.stabilizeVideo, true);
    assert.equal(out.captionEditorSpec.autoCutSilences, true);
    assert.equal(out.captionEditorSpec.exportMode, 'green_screen');
    assert.equal(out.captionEditorSpec.extractAudioFormat, 'mp3');
    assert.equal('hsl' in out.captionEditorSpec.colorGrade, false);
    assert.equal(out.sourceAssets.length, 2);
    assert.equal(out.captionEditorSpec.textOverlays[0].expandToFullVideo, true);
    assert.equal(out.captionEditorSpec.mediaOverlays[0].layout, 'split_top_bottom');

    await assert.rejects(
        () =>
            validateCaptionEditorRenderBody('user_42', {
                clips: [{ key: 'library-media/other_user/c1/clip1.mp4' }],
            }),
        (err: any) => err instanceof CaptionEditorError && err.statusCode === 403
    );

    // Verify cropMode, upscaleQuality, stock BGM URL, SFX, and auto toggles
    const full = await validateCaptionEditorRenderBody('user_42', {
        clips: [{ key: 'library-media/user_42/c1/clip1.mp4', cropMode: 'fill', transition: 'whipPan' }],
        auto: { autoEmoji: true, keywordEmphasis: true, faceAvoid: true },
        bgm: { url: 'https://8.8.8.8/audio/demo.mp3', volumeDb: -18 },
        sfx: [{ url: 'https://8.8.8.8/previews/0/1_lq.mp3', atMs: 1200, title: 'Whoosh', volumeDb: -6 }],
        upscaleQuality: 'uhd_2k',
    });
    assert.equal(full.captionEditorSpec.clips[0].cropMode, 'fill');
    assert.equal(full.captionEditorSpec.clips[0].transition, 'whipPan');
    assert.equal(full.captionEditorSpec.upscaleQuality, 'uhd_2k');
    assert.equal(full.captionEditorSpec.captionOverrides.autoEmoji, true);
    assert.equal(full.captionEditorSpec.bgmUrl, 'https://8.8.8.8/audio/demo.mp3');
    assert.equal(full.captionEditorSpec.sfx.length, 1);

    await assert.rejects(
        () =>
            validateCaptionEditorRenderBody('user_42', {
                clips: [{ key: 'library-media/user_42/c1/clip1.mp4' }],
                bgm: { url: 'https://127.0.0.1/secret.mp3' },
            }),
        (err: any) => err instanceof CaptionEditorError && err.code === 'INVALID_BGM_URL'
    );
});

test('groupWordsIntoCaptionSegments enforces <=4 words / 28 chars & >=140ms word highlight window', () => {
    const segs = groupWordsIntoCaptionSegments([
        { text: 'Welcome', startMs: 0, endMs: 40 },
        { text: 'creators', startMs: 80, endMs: 120 },
        { text: 'to', startMs: 130, endMs: 150 },
        { text: 'Trimqa', startMs: 160, endMs: 200 },
        { text: 'Studio', startMs: 210, endMs: 500 },
    ], 4);
    assert.equal(segs.length, 2);
    assert.equal(segs[0].words.length, 4);
    assert.ok(segs[0].words[0].endMs >= segs[0].words[0].startMs + 140);
    assert.equal(segs[1].words[0].word, 'Studio');

    assert.rejects(
        () => prepareCaptionEditorAudioBuffer({ audioBuffer: Buffer.alloc(4), filename: 'e.m4a', mimeType: 'audio/mp4' }),
        (err: any) => err instanceof CaptionEditorError && err.code === 'AUDIO_REQUIRED',
    );
});

test('POST /caption-editor/render returns 410 CAPTION_EDITOR_ON_DEVICE_ONLY (never sends video to Cloud CLI Sandbox)', async () => {
    const express = (await import('express')).default;
    const http = await import('node:http');
    const captionEditorRoutes = (await import('./caption-editor.routes')).default;

    const app = express();
    app.use(express.json());
    app.use(
        '/api/v1/caption-editor',
        (req: any, _res: any, next: any) => {
            req.user = { id: 'u_test_1' };
            next();
        },
        captionEditorRoutes,
    );

    const server = await new Promise<import('node:http').Server>((resolve) => {
        const s = http.createServer(app);
        s.listen(0, '127.0.0.1', () => resolve(s));
    });
    try {
        const addr = server.address() as import('node:net').AddressInfo;
        const res = await fetch(`http://127.0.0.1:${addr.port}/api/v1/caption-editor/render`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ clips: [{ key: 'library-media/u_test_1/c1/clip.mp4' }] }),
        });
        assert.equal(res.status, 410);
        const json: any = await res.json();
        assert.equal(json.error, 'CAPTION_EDITOR_ON_DEVICE_ONLY');

        // Also check roman_mix maps to roman on /translate validation path (missing captions -> 400).
        const trRes = await fetch(`http://127.0.0.1:${addr.port}/api/v1/caption-editor/translate`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ language: 'hi', scriptMode: 'roman_mix', segments: [] }),
        });
        assert.equal(trRes.status, 400);
    } finally {
        await new Promise<void>((resolve) => server.close(() => resolve()));
    }
});

test('prepareCaptionEditorAudioBuffer rejects audio longer than 10 minutes (605_000 ms)', async () => {
    await assert.rejects(
        () =>
            prepareCaptionEditorAudioBuffer({
                audioBuffer: Buffer.alloc(128, 1),
                filename: 'too_long.m4a',
                mimeType: 'audio/mp4',
                durationMs: 610_000,
            }),
        (err: any) => err instanceof CaptionEditorError && err.code === 'MEDIA_TOO_LONG' && err.statusCode === 400,
    );
});

test('alignWordsToSpeechIslands snaps delayed Gemini words onto acoustic speech onset', () => {
    // Acoustic silence from 0..1200ms and 2600..3100ms -> speech starts at 1200ms and 3100ms
    const silences = [
        { startMs: 0, endMs: 1200 },
        { startMs: 2600, endMs: 3100 },
    ];
    // Gemini estimated speech starting 700ms late at 1900ms and 3850ms
    const delayed = [
        { text: 'Hello', startMs: 1900, endMs: 2150 },
        { text: 'creators', startMs: 2200, endMs: 2550 },
        { text: 'watch', startMs: 3850, endMs: 4100 },
        { text: 'this', startMs: 4150, endMs: 4400 },
    ];
    const aligned = alignWordsToSpeechIslands(delayed, silences, 5000, 'gemini');
    assert.equal(aligned[0].startMs, 1200);
    assert.equal(aligned[1].startMs, 1500);
    assert.equal(aligned[2].startMs, 3100);
    assert.equal(aligned[3].startMs, 3400);
});
