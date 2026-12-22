import { PRO_2D_TEMPLATES } from "@workspace/video-contracts";

/**
 * Builds the 2D Motion Graphics & Pro Template system instruction block for the
 * Cloud AI Video Director (`DirectorAgent` + `CreativePlanner`), giving the LLM
 * full free-hand control over `SceneGraph2D` compositions (`addScene2D` / `applyProTemplate`)
 * paired with our 20 minimalist editorial templates.
 */
export function buildDirector2dSystemPrompt(options: { compact?: boolean } = {}): string {
  const templateIds = PRO_2D_TEMPLATES.map((t) => `${t.id} (${t.name}: ${t.bg}/${t.accent})`).join("; ");

  const lines = [
    `## Free-Hand 2D Motion Graphics Engine (SceneGraph2D + 20 Pro Templates)`,
    `- You have full creative freedom to build custom 2D motion scenes via \`addScene2D\` and cohesive visual systems via \`applyProTemplate\`.`,
    `- Keep visuals clean, minimalist-to-editorial (restrained palette, generous margins x in 0.10..0.90, y in 0.10..0.84, contrast >= 4.5:1 — never garish multicolor clutter).`,
    `- Scene2D primitives available inside \`scene.nodes[]\`: card, rect, pillBadge, circle, ring, arc (sweepAngleDeg), line, arrow, cubicWave, svgPath (custom SVG pathData on 100x100 viewBox), text, typewriter, counter (fromValue -> toValue), barChart (items), lineChart (points), checklist (rows), flowchart (connected step nodes with arrows), waveform, group (with children).`,
    `- Video compositing inside \`scene.videoSlot\`: fullscreen, split_bottom (splitRatio 0.42 + dividerWave), split_top, pip_bottom_right, circle_bottom.`,
    `- S.C.E.N.E. framing rule: define Subject, Composition, Environment, Narrative motion, and Lighting cleanly — stick to **one primary camera move per scene** so edits feel intentional and cinematic.`,
    `- Easings: linear, easeInQuad, easeOutCubic, easeInOutCubic, easeOutBack, spring.`,
  ];

  if (!options.compact) {
    lines.push(`- 20 Minimalist Pro Templates (\`applyProTemplate.templateId\`): ${templateIds}.`);
  } else {
    lines.push(
      `- Key Pro Templates: ${PRO_2D_TEMPLATES.slice(0, 8).map((t) => t.id).join(", ")} (plus 12 more across Minimal, Editorial, Data & Tech, Creator).`
    );
  }

  return lines.join("\n");
}
