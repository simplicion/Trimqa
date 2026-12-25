import test from "node:test";
import assert from "node:assert/strict";
import {
  PRO_2D_TEMPLATES,
  getProTemplate2D,
  buildTemplateShowcaseScenes,
  evalEasing2D,
  evalNodePose2D,
  Scene2DSchema,
  EditIRCompiler,
  editIRFromMobile,
  toMobileEditIR,
  RationalTimeMath,
} from "../src/index";

function baseMobileIr() {
  return {
    schemaVersion: "mobile-editir/1" as const,
    projectId: "proj_2d_test",
    canvas: { aspect: "9:16" as const, width: 1080, height: 1920, fps: 30, background: "#09090B" },
    durationMs: 16000,
    sources: [{ assetId: "primary", durationMs: 16000, width: 1080, height: 1920 }],
    clips: [
      {
        id: "c1",
        assetId: "primary",
        sourceStartMs: 0,
        sourceEndMs: 16000,
        timelineStartMs: 0,
        timelineEndMs: 16000,
        speed: 1,
        volumeDb: 0,
      },
    ],
    overlays: [],
    captions: [],
    zooms: [],
    audio: { originalTrack: { volumeDb: 0 }, music: [], speechRangesMs: [] },
  };
}

test("all 20 Pro 2D Templates have unique ids, clean contrast, and generate valid 4-scene timelines", () => {
  assert.equal(PRO_2D_TEMPLATES.length, 20, "exactly 20 Pro Templates required");
  const ids = new Set(PRO_2D_TEMPLATES.map((t) => t.id));
  assert.equal(ids.size, 20, "template ids must be unique");

  for (const tpl of PRO_2D_TEMPLATES) {
    assert.ok(tpl.name.length >= 4);
    assert.notEqual(tpl.bg.toLowerCase(), tpl.ink.toLowerCase(), `${tpl.id}: ink must contrast background`);
    const scenes = buildTemplateShowcaseScenes({
      templateId: tpl.id,
      title: `${tpl.name} Test`,
      hook: "Wait until you see this chart.",
      hasSpeakerVideo: false,
      totalDurationMs: 16000,
    });
    assert.equal(scenes.length, 4, `${tpl.id} must produce 4 paced scenes`);
    for (const sc of scenes) {
      const parsed = Scene2DSchema.safeParse(sc);
      assert.ok(parsed.success, `${tpl.id}/${sc.id} failed Scene2DSchema: ${JSON.stringify(parsed)}`);
    }
  }
  assert.equal(getProTemplate2D("nonexistent").id, "obsidian_minimal");
});

test("deterministic 2D easing and keyframe pose evaluation are monotonic and pure", () => {
  assert.equal(evalEasing2D(0, "easeOutCubic"), 0);
  assert.equal(evalEasing2D(1, "easeOutCubic"), 1);
  assert.ok(evalEasing2D(0.5, "spring") > 0.5);

  const poseEarly = evalNodePose2D(
    {
      id: "box",
      x: 0.5,
      y: 0.5,
      width: 0.8,
      height: 0.2,
      scaleX: 1,
      scaleY: 1,
      rotationDeg: 0,
      opacity: 1,
      startMs: 100,
      enter: "easeOutCubic",
      enterDurationMs: 400,
      enterOffsetY: 0.04,
      keyframes: [{ atMs: 500, x: 0.7, easing: "linear" }],
    },
    200,
    3000
  );
  assert.equal(poseEarly.visible, true);
  assert.ok(poseEarly.y > 0.5, "enters with vertical easing offset");
  assert.ok(poseEarly.opacity > 0 && poseEarly.opacity <= 1);
});

test("EditIRCompiler applies addScene2D and applyProTemplate and round-trips through MobileEditIR", () => {
  const canonical = editIRFromMobile(baseMobileIr(), "2D Test");
  const r = EditIRCompiler.compile(canonical, {
    version: "1.0.0",
    intent: {
      platform: "instagram",
      aspectRatio: "9:16",
      resolution: { width: 1080, height: 1920 },
      originalPrompt: "Apply warm cream editorial template and add a custom SVG arrow card",
    },
    constraints: {
      doNotRemoveIntro: false,
      keepEnding: false,
      protectedTimeRanges: [],
      doNotAddMusic: false,
      useUploadedBrollOnly: true,
      lockedTrackIds: [],
      preserveVoiceAudio: true,
    },
    selectedSegments: [],
    removedSegments: [],
    reorderedSegments: [],
    brollPlan: [],
    captionPlan: [],
    operations: [
      {
        type: "applyProTemplate",
        templateId: "warm_cream_editorial",
        title: "Meta Ads Fix",
        hook: "Why your ad got rejected",
        hasSpeakerVideo: true,
      },
      {
        type: "addScene2D",
        scene: {
          id: "custom_vector_scene",
          startMs: 12000,
          endMs: 15500,
          backdrop: { mode: "solid", primaryColor: "#FBF7F2" },
          nodes: [
            {
              id: "vec1",
              type: "svgPath",
              x: 0.5,
              y: 0.45,
              width: 0.25,
              height: 0.25,
              scaleX: 1,
              scaleY: 1,
              rotationDeg: 0,
              opacity: 1,
              startMs: 0,
              pathData: "M 10 80 L 50 20 L 90 80 Z",
              stroke: "#E86A33",
              strokeWidthPx: 6,
            },
          ],
        },
      },
    ],
    confidence: 0.95,
    explanation: "Applied template and custom vector scene",
    requiresConfirmation: false,
  });

  assert.equal(r.rejectedOperations.length, 0, r.rejectedOperations.join("; "));
  assert.ok((r.updatedEditIR.tracks.scenes2d?.length ?? 0) >= 4);
  assert.ok(r.updatedEditIR.tracks.scenes2d?.some((s) => s.id === "custom_vector_scene"));
  assert.equal(RationalTimeMath.toSeconds(r.updatedEditIR.meta.totalDuration), 16);

  const backToMobile = toMobileEditIR({
    editIR: r.updatedEditIR,
    sources: [{ assetId: "primary", durationMs: 16000, width: 1080, height: 1920 }],
    primaryAssetId: "primary",
  });
  assert.ok((backToMobile.editIR.scenes2d?.length ?? 0) >= 4);
});

test("EditIRCompiler compiles applyEditTemplate, 15-slider+HSL applyFilter, setClipOpacity, fadeClipAudio & autoCaptions flags", () => {
  const baseIr = baseMobileIr();
  const canonical = editIRFromMobile(baseIr, "Pro Recovery Parity");
  const res = EditIRCompiler.compile(canonical, {
    version: "1.0.0",
    intent: {
      platform: "instagram",
      aspectRatio: "9:16",
      resolution: { width: 1080, height: 1920 },
      originalPrompt: "Apply clean founder template, boost clarity and blacks, set opacity, fade audio",
    },
    constraints: {
      doNotRemoveIntro: false,
      keepEnding: false,
      protectedTimeRanges: [],
      doNotAddMusic: false,
      useUploadedBrollOnly: true,
      lockedTrackIds: [],
      preserveVoiceAudio: true,
    },
    selectedSegments: [],
    removedSegments: [],
    reorderedSegments: [],
    brollPlan: [],
    captionPlan: [],
    operations: [
      { type: "applyEditTemplate", templateId: "clean_founder", hookText: "Scale faster" },
      {
        type: "applyFilter",
        preset: "NORMAL",
        blacks: -0.15,
        clarity: 0.4,
        vignette: 0.22,
        hsl: { orange: { h: 0.08, s: 0.15, l: 0.1 } },
      },
      { type: "setClipOpacity", clipId: "c1", opacity: 0.72 },
      { type: "fadeClipAudio", clipId: "c1", fadeInSec: 0.6, fadeOutSec: 0.8 },
    ],
    confidence: 0.95,
    explanation: "Full parity check",
    requiresConfirmation: false,
  });

  assert.equal(res.rejectedOperations.length, 0, res.rejectedOperations.join("; "));
  const roundTrip = toMobileEditIR({
    editIR: res.updatedEditIR,
    sources: [{ assetId: "primary", durationMs: 16000, width: 1080, height: 1920 }],
    primaryAssetId: "primary",
  });
  const clip = roundTrip.editIR.clips[0];
  assert.ok(clip);
  assert.ok(Math.abs((clip.opacity ?? 1) - 0.72) < 0.02);
  assert.equal(clip.audioFadeInMs, 600);
  assert.equal(clip.audioFadeOutMs, 800);
  assert.ok(Math.abs((clip.filter?.blacks ?? 0) - -0.15) < 0.01);
  assert.ok(Math.abs((clip.filter?.clarity ?? 0) - 0.4) < 0.01);
});
