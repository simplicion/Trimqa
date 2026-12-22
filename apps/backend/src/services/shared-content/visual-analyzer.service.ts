import { execFile } from "child_process";
import fs from "fs";
import path from "path";
import { promisify } from "util";
import { AICompanyConfigService, aiProviderService } from "@workspace/ai";
import { YtDlpService } from "@workspace/video-engine-runtime";

const execFileAsync = promisify(execFile);

export type SharedVisionMode = "auto" | "gemini" | "openai" | "bridge" | "off";

export interface VisualAnalysisResult {
  modeUsed: SharedVisionMode | "text_only";
  awaitingBridge: boolean;
  bridgeDir?: string;
  frameCount: number;
  shotLog?: {
    version: "shotlog/1";
    shots: Array<{
      startMs: number;
      endMs: number;
      description: string;
      framing: string;
      onScreenText?: string;
      energy: string;
      visualStyleCue?: string;
    }>;
    overallVisualStyle?: string;
  };
}

export function resolveVisionMode(): SharedVisionMode {
  const raw = String(process.env.SHARED_VISION_MODE || "auto").toLowerCase().trim();
  if (raw === "gemini" || raw === "openai" || raw === "bridge" || raw === "off" || raw === "auto") {
    return raw;
  }
  return "auto";
}

function getFfmpegBinary(): string {
  return YtDlpService.getFfmpegPath() || "ffmpeg";
}

/**
 * Extracts up to `maxFrames` JPEG keyframes (<=512px wide) cleanly via ffmpeg.
 * Never throws: returns [] if ffmpeg is absent or media is unreadable.
 */
export async function sampleKeyframes(params: {
  mediaPath?: string | null;
  imagePaths?: string[];
  outDir: string;
  maxFrames?: number;
  durationSec?: number;
}): Promise<Array<{ tMs: number; path: string }>> {
  const maxFrames = Math.min(24, Math.max(1, params.maxFrames ?? 12));
  fs.mkdirSync(params.outDir, { recursive: true });

  // Direct carousel / image share: resize / copy straight into outDir.
  if (params.imagePaths && params.imagePaths.length > 0) {
    const out: Array<{ tMs: number; path: string }> = [];
    for (let i = 0; i < Math.min(params.imagePaths.length, maxFrames); i++) {
      const src = params.imagePaths[i];
      if (!fs.existsSync(src)) continue;
      const dst = path.join(params.outDir, `frame_${String(i + 1).padStart(2, "0")}.jpg`);
      try {
        await execFileAsync(getFfmpegBinary(), ["-y", "-i", src, "-vf", "scale='min(512,iw)':-2", "-q:v", "5", dst], {
          timeout: 15_000,
        });
        out.push({ tMs: i * 2500, path: dst });
      } catch {
        fs.copyFileSync(src, dst);
        out.push({ tMs: i * 2500, path: dst });
      }
    }
    return out;
  }

  if (!params.mediaPath || !fs.existsSync(params.mediaPath)) return [];

  const dur = Math.max(2, params.durationSec || 30);
  const fps = Math.max(0.1, Math.min(1.0, maxFrames / dur));
  const pattern = path.join(params.outDir, "frame_%02d.jpg");

  try {
    await execFileAsync(
      getFfmpegBinary(),
      [
        "-y",
        "-i",
        params.mediaPath,
        "-vf",
        `fps=${fps.toFixed(3)},scale='min(512,iw)':-2`,
        "-frames:v",
        String(maxFrames),
        "-q:v",
        "5",
        pattern,
      ],
      { timeout: 35_000 }
    );
  } catch (err: any) {
    console.warn("[SharedVisualAnalyzer] ffmpeg keyframe extraction skipped:", err?.message || err);
    return [];
  }

  const files = fs
    .readdirSync(params.outDir)
    .filter((f) => /^frame_\d+\.jpg$/i.test(f))
    .sort();
  const stepMs = Math.round((dur * 1000) / Math.max(1, files.length));
  return files.map((f, idx) => ({ tMs: idx * stepMs, path: path.join(params.outDir, f) }));
}

export async function analyzeVisuals(params: {
  companyId: string;
  itemId: string;
  frames: Array<{ tMs: number; path: string }>;
  contextNote?: string;
  modeOverride?: SharedVisionMode;
}): Promise<VisualAnalysisResult> {
  const mode = params.modeOverride ?? resolveVisionMode();
  if (mode === "off" || params.frames.length === 0) {
    return { modeUsed: mode === "off" ? "off" : "text_only", awaitingBridge: false, frameCount: params.frames.length };
  }

  if (mode === "bridge") {
    const bridgeRoot = path.resolve(process.cwd(), "uploads", "shared-bridge", params.itemId);
    fs.mkdirSync(bridgeRoot, { recursive: true });
    const manifest: Array<{ index: number; tMs: number; file: string }> = [];
    for (let i = 0; i < params.frames.length; i++) {
      const f = params.frames[i];
      const name = `frame_${String(i + 1).padStart(2, "0")}.jpg`;
      const target = path.join(bridgeRoot, name);
      if (path.resolve(f.path) !== path.resolve(target) && fs.existsSync(f.path)) {
        fs.copyFileSync(f.path, target);
      }
      manifest.push({ index: i + 1, tMs: f.tMs, file: name });
    }
    fs.writeFileSync(
      path.join(bridgeRoot, "pending_manifest.json"),
      JSON.stringify({ itemId: params.itemId, createdAt: new Date().toISOString(), note: params.contextNote || "", frames: manifest }, null, 2),
      "utf8"
    );
    return {
      modeUsed: "bridge",
      awaitingBridge: true,
      bridgeDir: bridgeRoot,
      frameCount: manifest.length,
    };
  }

  // Production path: try Gemini then OpenAI independently with 1-shot JSON repair retry.
  const providersToTry: Array<"gemini" | "openai"> =
    mode === "gemini" ? ["gemini"] : mode === "openai" ? ["openai"] : ["gemini", "openai"];

  const parseShotJson = (raw: string) => {
    const cleaned = raw.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
    const parsed = JSON.parse(cleaned);
    if (parsed && Array.isArray(parsed.shots) && parsed.shots.length > 0) return parsed;
    return null;
  };

  const { settings } = await AICompanyConfigService.getCompanyAISettings(params.companyId, { purpose: "director" }).catch(
    () => ({ settings: null as any })
  );
  if (!settings) {
    return { modeUsed: "text_only", awaitingBridge: false, frameCount: params.frames.length };
  }

  const contentParts: any[] = [
    {
      type: "text",
      text: `Analyze these ${params.frames.length} sequential keyframes from a social media post/video. Return ONLY valid JSON: { "overallVisualStyle": "...", "shots": [{ "startMs": 0, "endMs": 2500, "description": "...", "framing": "close_up|medium|wide|screen|card", "onScreenText": "...", "energy": "low|medium|high", "visualStyleCue": "..." }] }. Describe only what is visible.`,
    },
  ];
  for (const f of params.frames.slice(0, 12)) {
    if (!fs.existsSync(f.path)) continue;
    const b64 = fs.readFileSync(f.path).toString("base64");
    contentParts.push({ type: "image", mediaType: "image/jpeg", data: b64 });
  }

  for (const provider of providersToTry) {
    try {
      const client = await aiProviderService.getClient({ ...settings, aiProvider: provider }, { purpose: "director" });
      if (!client?.generateAgentTurn) continue;
      const resp = await client.generateAgentTurn(
        "You are a concise visual analyst for short-form social content. Output strict JSON only.",
        [{ role: "user", content: contentParts }],
        [],
        { max_tokens: 1800, temperature: 0.2, timeoutMs: 30_000 }
      );
      let parsed: any = null;
      try {
        parsed = parseShotJson(resp.text);
      } catch {
        // 1-shot JSON repair pass
        const repaired = await client.generate(
          `Fix this into valid JSON ONLY matching { "overallVisualStyle": string, "shots": [{ "startMs": number, "endMs": number, "description": string, "framing": string, "onScreenText": string, "energy": "low"|"medium"|"high" }] }:\n\n${resp.text.slice(0, 4000)}`,
          { max_tokens: 1400, temperature: 0, timeoutMs: 15_000 }
        );
        parsed = parseShotJson(repaired);
      }
      if (parsed) {
        return {
          modeUsed: provider,
          awaitingBridge: false,
          frameCount: params.frames.length,
          shotLog: {
            version: "shotlog/1",
            overallVisualStyle: typeof parsed.overallVisualStyle === "string" ? parsed.overallVisualStyle : undefined,
            shots: parsed.shots,
          },
        };
      }
    } catch (err: any) {
      console.warn(`[SharedVisualAnalyzer] ${provider} vision failed:`, err?.message || err);
    }
  }

  return { modeUsed: "text_only", awaitingBridge: false, frameCount: params.frames.length };
}

/** Deletes abandoned bridge keyframe directories older than maxAgeMs (default 24h). */
export function reapExpiredBridgeDirs(maxAgeMs = 24 * 60 * 60 * 1000): number {
  const root = path.resolve(process.cwd(), "uploads", "shared-bridge");
  if (!fs.existsSync(root)) return 0;
  let removed = 0;
  const now = Date.now();
  for (const entry of fs.readdirSync(root, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const dir = path.join(root, entry.name);
    try {
      const st = fs.statSync(dir);
      if (now - st.mtimeMs > maxAgeMs) {
        fs.rmSync(dir, { recursive: true, force: true });
        removed++;
      }
    } catch {}
  }
  return removed;
}
