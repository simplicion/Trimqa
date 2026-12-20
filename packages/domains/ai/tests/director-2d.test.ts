import test from "node:test";
import assert from "node:assert/strict";
import {
  buildDirectorToolDefinitions,
  validateDirectorToolCalls,
  EditIRCompiler,
  CreativeEditPlanSchema,
  editIRFromMobileMedia,
  toMobileEditIR,
  PRO_2D_TEMPLATES,
  Scene2DSchema,
} from "@workspace/video-contracts";
import { runDirectorAgent, wholeEditStages, type AgentApplyOutcome, type AgentReadTools } from "../src/builders/director-agent";
import { buildDirector2dSystemPrompt } from "../src/builders/director-2d-prompt";
import type { AIClient } from "../src/kernel/ai-provider.service";

const MEDIA = {
  durationMs: 16000,
  width: 1080,
  height: 1920,
  fps: 30,
  transcript: {
    words: [
      { text: "Most", startMs: 200, endMs: 450 },
      { text: "pipelines", startMs: 480, endMs: 900 },
      { text: "stall", startMs: 940, endMs: 1300 },
      { text: "on", startMs: 1340, endMs: 1500 },
      { text: "frame", startMs: 1540, endMs: 1900 },
      { text: "layout", startMs: 1950, endMs: 2400 },
    ],
  },
};

test("buildDirector2dSystemPrompt documents SceneGraph2D primitives, split layouts, and all 20 Pro Templates", () => {
  const full = buildDirector2dSystemPrompt();
  for (const tpl of PRO_2D_TEMPLATES) {
    assert.ok(full.includes(tpl.id), `Expected template ${tpl.id} in 2D Director prompt`);
  }
  for (const primitive of ["svgPath", "cubicWave", "flowchart", "barChart", "counter", "typewriter", "checklist", "group"]) {
    assert.ok(full.includes(primitive), `Expected primitive ${primitive} in 2D Director prompt`);
  }
  const compact = buildDirector2dSystemPrompt({ compact: true });
  assert.ok(compact.length < full.length);
  assert.ok(compact.includes("addScene2D"));
});

test("DirectorAgent plans unconstrained 2D motion scenes (split-screen, flowchart, svgPath, cubicWave, barChart, applyProTemplate)", async () => {
  let turn = 0;
  const mockClient: AIClient = {
    provider: "claude",
    generate: async () => "",
    generateStream: async () => "",
    generateWithTools: async () => ({ text: "", toolCalls: [] }),
    generateAgentTurn: async () => {
      turn++;
      const calls =
        turn === 1
          ? [
              {
                id: "tc_tpl",
                name: "applyProTemplate",
                args: {
                  templateId: "kinetic_diagram_flow",
                  title: "Edge 2D Engine",
                  hook: "How free-hand 2D motion runs on phone",
                  metricValue: "60fps",
                  metricLabel: "Canvas Throughput",
                  hasSpeakerVideo: true,
                },
              },
              {
                id: "tc_custom",
                name: "addScene2D",
                args: {
                  scene: {
                    id: "freehand_flowchart_scene",
                    startMs: 12000,
                    endMs: 15800,
                    role: "diagram",
                    backdrop: { mode: "dotGrid", primaryColor: "#18181B", accentColor: "#10B981" },
                    videoSlot: { layout: "split_bottom", splitRatio: 0.43, dividerColor: "#10B981", dividerWave: true },
                    nodes: [
                      {
                        id: "flow_diagram",
                        type: "flowchart",
                        x: 0.5,
                        y: 0.24,
                        width: 0.88,
                        height: 0.34,
                        scaleX: 1,
                        scaleY: 1,
                        rotationDeg: 0,
                        opacity: 1,
                        startMs: 60,
                        enter: "spring",
                        enterDurationMs: 420,
                        enterOffsetY: 0.02,
                        fill: "#222227",
                        stroke: "#34343B",
                        strokeWidthPx: 2,
                        radiusPx: 18,
                        textColor: "#FAFAFA",
                        accentColor: "#10B981",
                        rows: [
                          { label: "Prompt Graph", detail: "Zod", atMs: 100, highlight: false },
                          { label: "Audio Synth", detail: "48kHz", atMs: 320, highlight: false },
                          { label: "GPU Export", detail: "MP4", atMs: 540, highlight: true },
                        ],
                      },
                      {
                        id: "wave_accent",
                        type: "cubicWave",
                        x: 0.5,
                        y: 0.41,
                        width: 0.72,
                        height: 0.03,
                        scaleX: 1,
                        scaleY: 1,
                        rotationDeg: 0,
                        opacity: 0.9,
                        startMs: 200,
                        enter: "easeOutCubic",
                        enterDurationMs: 500,
                        enterOffsetY: 0,
                        stroke: "#10B981",
                        strokeWidthPx: 5,
                      },
                      {
                        id: "svg_arrow",
                        type: "svgPath",
                        x: 0.5,
                        y: 0.14,
                        width: 0.08,
                        height: 0.08,
                        scaleX: 1,
                        scaleY: 1,
                        rotationDeg: 0,
                        opacity: 1,
                        startMs: 260,
                        enter: "easeOutCubic",
                        enterDurationMs: 450,
                        enterOffsetY: 0,
                        pathData: "M 10 80 L 50 20 L 90 80",
                        stroke: "#10B981",
                        strokeWidthPx: 6,
                      },
                    ],
                  },
                },
              },
              {
                id: "tc_done",
                name: "finish_edit",
                args: { summary: "Applied Kinetic Diagram Pro template plus custom flowchart & cubicWave scene." },
              },
            ]
          : [{ id: "tc_done2", name: "finish_edit", args: { summary: "Complete" } }];
      return {
        text: "",
        toolCalls: calls,
        stopReason: "tool_use",
        assistantMessage: { role: "assistant", toolCalls: calls },
      };
    },
  };

  const baseIR = editIRFromMobileMedia(MEDIA, "proj_2d_director");
  const tools = buildDirectorToolDefinitions();
  assert.ok(tools.some((t) => t.function.name === "addScene2D"));
  assert.ok(tools.some((t) => t.function.name === "applyProTemplate"));

  const apply = (ops: any[], ir: typeof baseIR): AgentApplyOutcome<typeof baseIR> => {
    const plan = CreativeEditPlanSchema.parse({
      intent: { platform: "instagram", aspectRatio: "9:16", resolution: { width: 1080, height: 1920 }, originalPrompt: "2D diagram" },
      constraints: baseIR.constraints,
      selectedSegments: [],
      removedSegments: [],
      reorderedSegments: [],
      brollPlan: [],
      captionPlan: [],
      operations: ops,
      confidence: 0.96,
      explanation: "Applied 2D plan",
      requiresConfirmation: false,
    });
    const compiled = EditIRCompiler.compile(ir, plan);
    return {
      ir: compiled.updatedEditIR,
      results: ops.map(() =>
        compiled.rejectedOperations.length === 0
          ? { status: "applied", changes: compiled.appliedOperations }
          : { status: "rejected", reason: compiled.rejectedOperations.join("; ") }
      ),
      applied: compiled.appliedOperations,
      rejected: compiled.rejectedOperations,
      compiled: ops,
    };
  };

  const read: AgentReadTools<typeof baseIR> = {
    getWords: () => "0.2s:Most 0.5s:pipelines 0.9s:stall",
    getShots: () => "0-16s medium talking head shot",
    getTimelineSummary: (ir) => `duration=${MEDIA.durationMs}ms scenes2d=${ir.tracks.scenes2d?.length ?? 0}`,
  };

  const outcome = await runDirectorAgent({
    client: mockClient,
    system: buildDirector2dSystemPrompt(),
    firstMessage: "Apply Kinetic Diagram template and add an animated flowchart + cubicWave scene at the end.",
    stages: [{ id: "2d_pass", label: "2D Motion", tools: ["applyProTemplate", "addScene2D", "addSfx"], brief: "Add free-hand 2D graphics." }],
    initialIR: baseIR,
    apply,
    read,
  });

  assert.equal(outcome.rejected.length, 0, outcome.rejected.join("; "));
  assert.ok((outcome.ir.tracks.scenes2d?.length ?? 0) >= 4);
  const custom = outcome.ir.tracks.scenes2d?.find((s) => s.id === "freehand_flowchart_scene");
  assert.ok(custom, "Expected freehand_flowchart_scene to compile into EditIR");
  Scene2DSchema.parse(custom);
  assert.ok(custom.nodes.some((n) => n.type === "flowchart"));
  assert.ok(custom.nodes.some((n) => n.type === "cubicWave"));
  assert.ok(custom.nodes.some((n) => n.type === "svgPath"));

  const mobile = toMobileEditIR({
    editIR: outcome.ir,
    sources: [{ assetId: "primary", durationMs: MEDIA.durationMs, width: 1080, height: 1920 }],
    primaryAssetId: "primary",
  });
  assert.ok((mobile.editIR.scenes2d?.length ?? 0) >= 4);
  assert.ok(validateDirectorToolCalls([{ name: "applyProTemplate", args: { templateId: "obsidian_minimal" } }]).errors.length === 0);
});
