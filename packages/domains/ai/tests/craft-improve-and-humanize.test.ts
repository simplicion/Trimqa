/**
 * Tests for upgraded creator rubrics (2025/2026 Instagram/YouTube/LinkedIn signals, anti-slop lexicon, burstiness).
 * Run: npx tsx --test packages/domains/ai/tests/craft-improve-and-humanize.test.ts
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { PLATFORM_CRAFT, PlatformCopyLinter, TextHumanizer } from '../src/content/craft';

test('TextHumanizer.measureBurstiness flags uniform cadence and attaches metrics to detect()', () => {
    const uniform = [
        'Creators need consistent habits every single day.',
        'Video editing takes focused effort every single week.',
        'Audiences appreciate clear hooks during every single post.',
        'Growth follows disciplined testing across every single month.',
    ].join(' ');
    const bLow = TextHumanizer.measureBurstiness(uniform);
    assert.equal(bLow.sentenceCount, 4);
    assert.equal(bLow.monotoneWarning, true);

    const punchy = 'Stop guessing. When we audited 42 Creator accounts last Tuesday, 38 lost half their viewers inside 1.4 seconds because of slow greetings! Fix frame one first. Then watch your DM shares climb.';
    const bHigh = TextHumanizer.measureBurstiness(punchy);
    assert.equal(bHigh.monotoneWarning, false);
    assert.ok(bHigh.coefficientOfVariation > bLow.coefficientOfVariation);

    const report = TextHumanizer.detect(uniform);
    assert.ok(report.burstiness);
    assert.equal(report.burstiness.sentenceCount, 4);
});

test('TextHumanizer catches newly added AI phrases without breaking plain prose', () => {
    const slopText = "In a world where creators double down on views, let's unpack the thought-provoking trend quietly reshaping retention. The bottom line is speed wins.";
    const hits = TextHumanizer.findSlop(slopText);
    assert.ok(hits.includes('in a world where'));
    assert.ok(hits.includes("let's unpack"));
    assert.ok(hits.includes('thought-provoking'));
    assert.ok(hits.includes('double down on'));
    assert.ok(hits.includes('quietly reshaping'));
    assert.ok(hits.includes('the bottom line is'));

    const cleaned = TextHumanizer.humanize(slopText);
    assert.ok(cleaned.totalCleaned >= 6);
    assert.ok(!cleaned.cleanedText.toLowerCase().includes("let's unpack"));
});

test('PlatformCopyLinter flags engagement bait and dense LinkedIn walls of text', () => {
    const liWall = new Array(80).fill('word').join(' ') + ' Thoughts?';
    const lint = PlatformCopyLinter.analyze('linkedin', liWall);
    assert.ok(lint.checks.some((c) => c.check === 'DWELL_READABILITY' && c.status === 'WARN'));
    assert.ok(lint.checks.some((c) => c.check === 'STOCK_PHRASES' && c.status === 'WARN'));
});

test('PLATFORM_CRAFT reflects 2025/2026 distribution signals across Instagram, YouTube, and LinkedIn', () => {
    assert.ok(PLATFORM_CRAFT.instagram.playbook.some((p) => p.includes('DM sends') || p.includes('skip-rate')));
    assert.ok(PLATFORM_CRAFT.youtube.playbook.some((p) => p.includes('Viewed-vs-Swiped-Away')));
    assert.ok(PLATFORM_CRAFT.linkedin.playbook.some((p) => p.includes('Semantic Depth')));
});
