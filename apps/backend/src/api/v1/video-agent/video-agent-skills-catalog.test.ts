import assert from 'node:assert/strict';
import { test } from 'node:test';
import { BUILT_IN_VIDEO_SKILLS } from './video-agent-skills-catalog';

test('built-in skills catalog has unique slugs and valid markdown instructions', () => {
    const slugs = new Set<string>();
    assert.ok(BUILT_IN_VIDEO_SKILLS.length >= 25, 'Expected comprehensive extracted catalog');
    for (const s of BUILT_IN_VIDEO_SKILLS) {
        assert.ok(!slugs.has(s.slug), `Duplicate slug: ${s.slug}`);
        slugs.add(s.slug);
        assert.ok(s.name.length >= 3);
        assert.ok(s.description.length >= 10);
        assert.ok(s.instructionsMd.length >= 40, `Instructions too short for ${s.slug}`);
        assert.ok(Array.isArray(s.tags) && s.tags.length >= 1);
    }
});

test('includes exactly 5 base building-block skills and covers both source projects', () => {
    const base = BUILT_IN_VIDEO_SKILLS.filter((s) => s.isBase);
    assert.equal(base.length, 5);
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.source === 'video_editing'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.source === 'rahul_vidat'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.slug === 'reel-image2pipe-renderer'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.slug === '2d-animation'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.slug === 'mma-animation'));
    assert.ok(BUILT_IN_VIDEO_SKILLS.some((s) => s.slug === 'arch-diagram'));
});
