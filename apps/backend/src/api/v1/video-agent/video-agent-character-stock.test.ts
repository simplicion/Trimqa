import test from 'node:test';
import assert from 'node:assert/strict';

import { validateJobInstructionsAndAssets } from './video-agent-guard';
import { resolveBuiltInSkillsForJob } from './video-agent-skills-catalog';
import { curateMediaForRenderJob } from './video-agent-stock-curator';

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
