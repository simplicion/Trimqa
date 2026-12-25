import assert from 'node:assert/strict';
import { test } from 'node:test';
import { BUILT_IN_VIDEO_SKILLS, resolveBuiltInSkillsForJob } from './video-agent-skills-catalog';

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
    const threeD = BUILT_IN_VIDEO_SKILLS.find((s) => s.slug === '3d-pbr-cinematic-engine');
    assert.ok(threeD && threeD.category === '3d_cgi');
    assert.match(threeD.instructionsMd, /Procedural Modeling/);
    assert.match(threeD.instructionsMd, /PBR Materials/);
    assert.match(threeD.instructionsMd, /Instancing/);
    assert.match(threeD.instructionsMd, /Shadow Mapping/);
    assert.match(threeD.instructionsMd, /Water/);
    assert.match(threeD.instructionsMd, /Emissive Lighting/);
    assert.match(threeD.instructionsMd, /Particle System/);
    assert.match(threeD.instructionsMd, /Bloom/);
    assert.match(threeD.instructionsMd, /Simplicity Override/);
    assert.match(threeD.instructionsMd, /useLayoutEffect/);

    const autoResolved = resolveBuiltInSkillsForJob({ prompt: 'Create a 3D spinning titanium object' });
    assert.ok(autoResolved.resolved.some((s) => s.slug === '3d-pbr-cinematic-engine'));
    assert.equal(autoResolved.resolved.filter((s) => s.isBase).length, 5);
});
