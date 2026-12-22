/** Run: npx tsx --test packages/video-contracts/tests/captioncat-importer.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import {
  convertCaptionCatPresetToV2,
  isCaptionCatPresetJson,
  mapCaptionCatFontToAllowlist,
  parseCssColorToHex,
} from "../src/captioncat-importer";
import { CAPTION_FONT_ALLOWLIST } from "../src/caption-templates";
import { CaptionStyleV2Schema } from "../src/caption-style-v2";

function makeMinimalCaptionCatPreset(overrides: Record<string, unknown> = {}) {
  return {
    id: "sample-punch",
    name: "Sample Punch",
    schemaVersion: 1,
    captionLayout: {
      rowsPerPage: { mode: "fixed", count: 1 },
      breaking: { rowBreakPauseThresholdSeconds: 0.3 },
    },
    design: {
      entity: "viewport",
      id: "viewport",
      children: [
        {
          entity: "compositionArea",
          id: "compositionArea",
          children: [
            {
              entity: "page",
              id: "page",
              components: [
                {
                  component: "backgroundStyle",
                  props: {
                    enabled: { type: "boolean", value: false },
                    fill: { type: "paint", value: { type: "solid", color: "rgb(44,255,5)" } },
                  },
                },
                { component: "animation", preset: "pop", phase: "enter", durationSeconds: 0.125 },
              ],
              children: [
                {
                  entity: "row",
                  id: "row:default",
                  children: [
                    {
                      entity: "word",
                      id: "word:default",
                      components: [
                        {
                          component: "text",
                          props: {
                            color: { type: "paint", value: { type: "solid", color: "rgb(255,255,255)" } },
                            caseTransform: { type: "string", value: "uppercase" },
                            letterSpacing: { type: "number", value: 1 },
                          },
                          effects: [
                            {
                              effect: "stroke",
                              id: "s1",
                              props: {
                                enabled: { type: "boolean", value: true },
                                color: { type: "paint", value: { type: "solid", color: "rgba(0, 0, 0)" } },
                                width: { type: "number", value: 4 },
                              },
                            },
                            {
                              effect: "shadow",
                              id: "sh1",
                              props: {
                                enabled: { type: "boolean", value: true },
                                blurRadius: { type: "number", value: 0 },
                                offset: { type: "vector2", value: { x: 7, y: 4 } },
                                color: { type: "paint", value: { type: "solid", color: "rgba(0,0,0,0.85)" } },
                              },
                            },
                          ],
                        },
                        {
                          component: "font",
                          props: {
                            family: { type: "fontFamily", value: ["Bangers", "Arimo"] },
                            size: { type: "number", value: 58 },
                            weight: { type: "fontWeight", value: 700 },
                          },
                        },
                      ],
                    },
                    {
                      entity: "word",
                      id: "word:current",
                      components: [
                        {
                          component: "text",
                          props: {
                            color: { type: "paint", value: { type: "solid", color: "yellow" } },
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
    },
    ...overrides,
  };
}

test("parseCssColorToHex handles hex, rgb, rgba, 3-arg rgba quirk, and named colors", () => {
  assert.equal(parseCssColorToHex("#fff"), "#FFFFFF");
  assert.equal(parseCssColorToHex("#ffd900"), "#FFD900");
  assert.equal(parseCssColorToHex("rgb(44, 255, 5)"), "#2CFF05");
  assert.equal(parseCssColorToHex("rgba(0, 0, 0)"), "#000000");
  assert.equal(parseCssColorToHex("rgba(255, 255, 255, 0.5)"), "#FFFFFF80");
  assert.equal(parseCssColorToHex("yellow"), "#FFFF00");
  assert.equal(parseCssColorToHex("not-a-color"), null);
});

test("mapCaptionCatFontToAllowlist always returns a bundled OFL/Apache font", () => {
  const allowed = new Set(Object.keys(CAPTION_FONT_ALLOWLIST));
  for (const f of ["Bangers", "Arimo", "Times New Roman", "Georgia", "Helvetica Neue", "Sour Gummy", "UnknownCustomFont"]) {
    const mapped = mapCaptionCatFontToAllowlist([f]);
    assert.ok(allowed.has(mapped), `${f} mapped to non-allowlisted font ${mapped}`);
  }
});

test("isCaptionCatPresetJson discriminates CaptionCat ECS docs from 180 preset JSON", () => {
  assert.equal(isCaptionCatPresetJson(makeMinimalCaptionCatPreset()), true);
  assert.equal(isCaptionCatPresetJson({ name: "My Preset", templateId: "IMPACT_BOLD", overrides: {} }), false);
  assert.equal(isCaptionCatPresetJson({ schemaVersion: 2, design: { entity: "viewport" } }), false);
  assert.equal(isCaptionCatPresetJson(null), false);
});

test("convertCaptionCatPresetToV2 outputs valid CaptionStyleV2 with MIT attribution", () => {
  const res = convertCaptionCatPresetToV2(makeMinimalCaptionCatPreset());
  assert.equal(res.id, "CC_SAMPLE_PUNCH");
  assert.equal(res.name, "Sample Punch");
  assert.match(res.sourceAttribution, /captioncat.*MIT/i);
  assert.deepEqual(CaptionStyleV2Schema.parse(res.styleV2), res.styleV2);
  assert.equal(res.styleV2.typography.fonts.latin, "Anton");
  assert.equal(res.styleV2.typography.case, "upper");
  assert.equal(res.styleV2.paint.strokes[0]?.widthPx, 4);
  assert.equal(res.styleV2.paint.shadow?.xPx, 7);
  assert.equal(res.styleV2.paint.shadow?.yPx, 4);
  assert.equal(res.styleV2.words.active.color, "#FFFF00");
  assert.equal(res.styleV2.motion.groupEnter.type, "pop");
  assert.equal(res.styleV2.motion.activeWord.type, "scale-spring");
  assert.equal(res.styleV2.layout.maxLines, 1);
  assert.equal(res.styleV2.grouping.pauseBreakMs, 300);
});

test("convertCaptionCatPresetToV2 handles gradient fills, active word boxes, wipeReveal, and pill backgrounds", () => {
  const base = makeMinimalCaptionCatPreset({ id: "gold-box", name: "Gold Box" }) as any;
  const page = base.design.children[0].children[0];
  page.components[0].props.enabled.value = true;
  const wordDefault = page.children[0].children[0];
  wordDefault.components[0].props.color = {
    type: "paint",
    value: {
      type: "linear-gradient",
      stops: [
        { offset: 0, color: "#ffffff" },
        { offset: 1, color: "#fd0053" },
      ],
    },
  };
  const wordCurrent = page.children[0].children[1];
  wordCurrent.components.push({
    component: "backgroundStyle",
    props: {
      enabled: { type: "boolean", value: true },
      fill: { type: "paint", value: { type: "solid", color: "#ffd900" } },
    },
  });
  wordCurrent.effects = [{ effect: "wipeReveal", id: "w1", props: {} }];

  const res = convertCaptionCatPresetToV2(base, { overrideId: "CC_CUSTOM_BOX", overrideName: "Custom Box" });
  assert.equal(res.id, "CC_CUSTOM_BOX");
  assert.deepEqual(res.styleV2.paint.fill, { type: "gradient", top: "#FFFFFF", bottom: "#FD0053" });
  assert.equal(res.styleV2.paint.background.mode, "pill");
  assert.equal(res.styleV2.paint.background.color, "#2CFF05");
  assert.equal(res.styleV2.words.active.background?.color, "#FFD900");
  assert.equal(res.styleV2.motion.groupEnter.type, "mask-wipe");
  assert.equal(res.styleV2.motion.activeWord.type, "box-slide");
});

test("convertCaptionCatPresetToV2 rejects invalid documents cleanly", () => {
  assert.throws(() => convertCaptionCatPresetToV2({ schemaVersion: 1, id: "bad", design: { entity: "div", id: "x" } }));
  assert.throws(() => convertCaptionCatPresetToV2({}));
});
