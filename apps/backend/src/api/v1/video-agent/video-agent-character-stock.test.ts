import test from 'node:test';
import assert from 'node:assert/strict';

import { validateJobInstructionsAndAssets } from './video-agent-guard';
import { resolveBuiltInSkillsForJob } from './video-agent-skills-catalog';
import { curateMediaForRenderJob } from './video-agent-stock-curator';
import {
    createUserCharacter,
    getCharacterPreviewSession,
    sanitizeCharacterCode,
    sanitizeVisualSpec,
    startCharacterPreviewSession,
} from './video-agent-characters.service';
import { prisma } from '@workspace/db';

test('opt-in stock media & effect flags default strictly to false and preserve opted-in true', () => {
    const defaults = validateJobInstructionsAndAssets({
        userId: 'u_test',
        instructions: { inputMode: 'script', aspectRatio: '9:16' },
    });
    assert.equal(defaults.instructions.useStockImages, false);
    assert.equal(defaults.instructions.useBackgroundMusic, false);
    assert.equal(defaults.instructions.useSoundEffects, false);
    assert.equal(defaults.instructions.useVideoEffects, false);

    const optedIn = validateJobInstructionsAndAssets({
        userId: 'u_test',
        instructions: {
            inputMode: 'script',
            useStockImages: true,
            useBackgroundMusic: true,
            useSoundEffects: false,
            useVideoEffects: true,
        },
    });
    assert.equal(optedIn.instructions.useStockImages, true);
    assert.equal(optedIn.instructions.useBackgroundMusic, true);
    assert.equal(optedIn.instructions.useSoundEffects, false);
    assert.equal(optedIn.instructions.useVideoEffects, true);
});

test('speakingCharacterId is stripped in video mode and allowed in script and voice modes', () => {
    const vid = validateJobInstructionsAndAssets({
        userId: 'u_test',
        instructions: { inputMode: 'video', speakingCharacterId: 'char_123' },
    });
    assert.equal(vid.instructions.speakingCharacterId, undefined);

    const scr = validateJobInstructionsAndAssets({
        userId: 'u_test',
        instructions: { inputMode: 'script', speakingCharacterId: 'char_123' },
    });
    assert.equal(scr.instructions.speakingCharacterId, 'char_123');

    const voice = validateJobInstructionsAndAssets({
        userId: 'u_test',
        instructions: { inputMode: 'voice', speakingCharacterId: 'char_456' },
    });
    assert.equal(voice.instructions.speakingCharacterId, 'char_456');
});

test('resolveBuiltInSkillsForJob attaches reference-inspired motion, stock, SFX & character skills conditionally', () => {
    const plain = resolveBuiltInSkillsForJob({
        prompt: 'Simple clean text explainer',
        useStockImages: false,
        useSoundEffects: false,
        hasSpeakingCharacter: false,
    });
    const plainSlugs = new Set(plain.resolved.map((s) => s.slug));
    assert.equal(plainSlugs.has('stock-broll-card-compositor'), false);
    assert.equal(plainSlugs.has('split-screen-character-presenter'), false);

    const full = resolveBuiltInSkillsForJob({
        prompt: 'SaaS bento UI workflow dashboard explainer',
        useStockImages: true,
        useSoundEffects: true,
        hasSpeakingCharacter: true,
    });
    const fullSlugs = new Set(full.resolved.map((s) => s.slug));
    assert.ok(fullSlugs.has('bento-ui-saas-explainer'));
    assert.ok(fullSlugs.has('stock-broll-card-compositor'));
    assert.ok(fullSlugs.has('split-screen-character-presenter'));
    assert.ok(fullSlugs.has('sound-sfx-choreography'));
});

test('curateMediaForRenderJob skips network when all checkboxes are unchecked (false)', async () => {
    const plan = await curateMediaForRenderJob({
        prompt: 'Explain AI social automation',
        useStockImages: false,
        useBackgroundMusic: false,
        useSoundEffects: false,
        useVideoEffects: false,
    });
    assert.equal(plan, null);
});

test('sanitizeCharacterCode & sanitizeVisualSpec preserve valid CLI character TSX code and reject oversized code', () => {
    const sampleTsx = "import React from 'react'; export const CustomCharacter: React.FC<any> = () => <svg />;";
    assert.equal(sanitizeCharacterCode(sampleTsx), sampleTsx);
    assert.equal(sanitizeCharacterCode('   '), null);
    assert.throws(() => sanitizeCharacterCode('x'.repeat(120_005)), /size limit/i);

    const spec = sanitizeVisualSpec({ hairStyle: 'bob', outfitColor: '#EA580C', glasses: 'round', headphones: true });
    assert.equal(spec.hairStyle, 'bob');
    assert.equal(spec.outfitColor, '#EA580C');
    assert.equal(spec.glasses, 'round');
    assert.equal(spec.headphones, true);
});

test('startCharacterPreviewSession dispatches to project CLI agent & createUserCharacter persists TSX code', async () => {
    const db = prisma as any;
    const origAcc = db.userVideoAgentAccount;
    const origSess = db.videoAgentCharacterSession;
    const origChar = db.videoAgentCharacter;
    const sessions: any[] = [];
    const savedChars: any[] = [];

    db.userVideoAgentAccount = {
        findMany: async ({ where }: any) =>
            where.projectId === 'proj_cli'
                ? [
                      {
                          id: 'acc_claude',
                          userId: where.userId,
                          projectId: 'proj_cli',
                          provider: 'CLAUDE_CODE',
                          status: 'CONNECTED',
                          isDefault: true,
                      },
                  ]
                : [],
    };
    db.videoAgentCharacterSession = {
        create: async ({ data }: any) => {
            const row = { id: 'csess_test_1', ...data, visualSpecJson: {}, createdAt: new Date(), updatedAt: new Date() };
            sessions.push(row);
            return row;
        },
        findFirst: async ({ where }: any) => sessions.find((s) => s.id === where.id && s.userId === where.userId) || null,
    };
    db.videoAgentCharacter = {
        create: async ({ data }: any) => {
            const row = { id: 'char_persisted_1', ...data, createdAt: new Date(), updatedAt: new Date() };
            savedChars.push(row);
            return row;
        },
    };

    try {
        // Fails cleanly when no CLI engine is connected in target project
        await assert.rejects(
            () =>
                startCharacterPreviewSession({
                    userId: 'u_char',
                    projectId: 'proj_empty',
                    descriptionPrompt: 'Cyberpunk tech founder in neon blazer',
                }),
            (err: any) => err?.code === 'AGENT_NOT_CONNECTED'
        );

        // Enqueues CLI preview session on connected CLAUDE_CODE account
        const sess = await startCharacterPreviewSession({
            userId: 'u_char',
            projectId: 'proj_cli',
            descriptionPrompt: 'Cyberpunk tech founder in navy jacket with glasses',
        });
        assert.equal(sess.provider, 'CLAUDE_CODE');
        assert.equal(sess.status, 'queued');

        // Polling returns the CLI-generated TSX code & portrait
        sessions[0].status = 'ready';
        sessions[0].characterCode = 'export const CustomCharacter = () => <svg />;';
        sessions[0].previewImageKey = 'video-agent-characters/u_char/proj_cli/char.png';
        sessions[0].previewImageUrl = 'https://cdn.test/char.png';
        const polled = await getCharacterPreviewSession({
            userId: 'u_char',
            projectId: 'proj_cli',
            sessionId: sess.id,
        });
        assert.equal(polled.status, 'ready');
        assert.match(String(polled.characterCode || ''), /CustomCharacter/);

        // Saving character persists TSX code & provider
        const saved = await createUserCharacter({
            userId: 'u_char',
            projectId: 'proj_cli',
            name: 'Cyber Host',
            descriptionPrompt: polled.descriptionPrompt,
            characterCode: polled.characterCode,
            generatedByProvider: polled.provider,
            previewImageKey: polled.previewImageKey,
            previewImageUrl: polled.previewImageUrl,
        });
        assert.equal(saved.characterCode, polled.characterCode);
        assert.equal(saved.generatedByProvider, 'CLAUDE_CODE');
    } finally {
        db.userVideoAgentAccount = origAcc;
        db.videoAgentCharacterSession = origSess;
        db.videoAgentCharacter = origChar;
    }
});
