import { execFile } from 'child_process';
import os from 'os';
import { promisify } from 'util';

const execFileAsync = promisify(execFile);
const SANDBOX_IMAGE = process.env.RENDER_SANDBOX_IMAGE || 'trimqa/render-sandbox:latest';

export interface WorkerHealthSnapshot {
    checkedAt: string;
    hostname: string;
    status: 'ready' | 'degraded';
    dockerReady: boolean;
    sandboxImageReady: boolean;
    binaries: {
        ffmpeg: boolean;
        ffprobe: boolean;
        chromium: boolean;
        claude: boolean;
        agy: boolean;
        devin: boolean;
        codex: boolean;
        kilo: boolean;
        copilot: boolean;
        gemini: boolean;
        opencode: boolean;
        cline: boolean;
        goose: boolean;
        kiro: boolean;
        qwen: boolean;
        aider: boolean;
        vibe: boolean;
        acli: boolean;
        runAgentCli: boolean;
        piperTts: boolean;
        remotionTemplate: boolean;
        whisper: boolean;
        threeJs: boolean;
        geminiTts: boolean;
        manim: boolean;
        moviepy: boolean;
        blender: boolean;
        rapier3d: boolean;
        postprocessing: boolean;
        toneJs: boolean;
        lottie: boolean;
        r3fDrei: boolean;
        sfxSynth: boolean;
        autoEditor: boolean;
        gsap: boolean;
        hyperframes: boolean;
        openverseFetch: boolean;
        rbxStudio: boolean;
        glHtmlRender: boolean;
        audioQaSuite: boolean;
        sfxLibrary: boolean;
        threeDAssets: boolean;
        skillsLibrary: boolean;
    };
    resources: {
        cpuCount: number;
        freeMemoryMb: number;
        totalMemoryMb: number;
        activeJobs: number;
        maxConcurrency: number;
    };
    r2Configured: boolean;
    vaultConfigured: boolean;
    issues: string[];
}

async function runQuick(cmd: string, args: string[], timeoutMs = 8000): Promise<{ ok: boolean; stdout: string }> {
    try {
        const res = await execFileAsync(cmd, args, { timeout: timeoutMs });
        return { ok: true, stdout: String(res.stdout || '') };
    } catch {
        return { ok: false, stdout: '' };
    }
}

export async function checkWorkerResources(activeJobs: number, maxConcurrency: number): Promise<WorkerHealthSnapshot> {
    const issues: string[] = [];
    const dockerPing = await runQuick('docker', ['info', '--format', '{{.ServerVersion}}']);
    const dockerReady = dockerPing.ok;
    if (!dockerReady) issues.push('Docker daemon is not reachable');

    let sandboxImageReady = false;
    const binaries = {
        ffmpeg: false,
        ffprobe: false,
        chromium: false,
        claude: false,
        agy: false,
        devin: false,
        codex: false,
        kilo: false,
        copilot: false,
        gemini: false,
        opencode: false,
        cline: false,
        goose: false,
        kiro: false,
        qwen: false,
        aider: false,
        vibe: false,
        acli: false,
        runAgentCli: false,
        piperTts: false,
        remotionTemplate: false,
        whisper: false,
        threeJs: false,
        geminiTts: Boolean((process.env.GEMINI_API_KEY || '').trim()),
        manim: false,
        moviepy: false,
        blender: false,
        rapier3d: false,
        postprocessing: false,
        toneJs: false,
        lottie: false,
        r3fDrei: false,
        sfxSynth: false,
        autoEditor: false,
        gsap: false,
        hyperframes: false,
        openverseFetch: false,
        rbxStudio: false,
        glHtmlRender: false,
        audioQaSuite: false,
        sfxLibrary: false,
        threeDAssets: false,
        skillsLibrary: false,
    };

    if (dockerReady) {
        const imgCheck = await runQuick('docker', ['image', 'inspect', SANDBOX_IMAGE, '--format', '{{.Id}}']);
        sandboxImageReady = imgCheck.ok;
        if (!sandboxImageReady) {
            issues.push(`Sandbox image ${SANDBOX_IMAGE} is not built`);
        } else {
            const probeScript = [
                'command -v ffmpeg >/dev/null && echo ffmpeg',
                'command -v ffprobe >/dev/null && echo ffprobe',
                'command -v chromium >/dev/null && echo chromium',
                'command -v claude >/dev/null && echo claude',
                'command -v agy >/dev/null && echo agy',
                'command -v devin >/dev/null && echo devin',
                'command -v codex >/dev/null && echo codex',
                'command -v kilo >/dev/null && echo kilo',
                'command -v copilot >/dev/null && echo copilot',
                'command -v gemini >/dev/null && echo gemini',
                'command -v opencode >/dev/null && echo opencode',
                'command -v cline >/dev/null && echo cline',
                'command -v goose >/dev/null && echo goose',
                'command -v kiro-cli >/dev/null && echo kiro',
                'command -v qwen >/dev/null && echo qwen',
                'command -v aider >/dev/null && echo aider',
                'command -v vibe >/dev/null && echo vibe',
                'command -v acli >/dev/null && echo acli',
                'command -v run-agent-cli >/dev/null && echo runAgentCli',
                'command -v tts-generate >/dev/null && echo piperTts',
                'command -v whisper-transcribe >/dev/null && echo whisper',
                'command -v manim >/dev/null && echo manim',
                'command -v blender >/dev/null && echo blender',
                'command -v sfx-synth >/dev/null && echo sfxSynth',
                'command -v auto-editor >/dev/null && echo autoEditor',
                'command -v hyperframe-render >/dev/null && echo hyperframes',
                'command -v openverse-fetch >/dev/null && echo openverseFetch',
                '/opt/motion-venv/bin/python -c "import moviepy" >/dev/null 2>&1 && echo moviepy',
                '[ -d /opt/template-remotion/node_modules ] && echo remotion',
                '[ -d /opt/template-remotion/node_modules/gsap ] && echo gsap',
                '[ -d /opt/template-remotion/node_modules/three ] && echo threeJs',
                '[ -d /opt/template-remotion/node_modules/@dimforge/rapier3d-compat ] && echo rapier3d',
                '[ -d /opt/template-remotion/node_modules/postprocessing ] && echo postprocessing',
                '[ -d /opt/template-remotion/node_modules/tone ] && echo toneJs',
                '[ -d /opt/template-remotion/node_modules/@remotion/lottie ] && echo lottie',
                '[ -d /opt/template-remotion/node_modules/@react-three/drei ] && echo r3fDrei',
                'command -v rbx-render >/dev/null && [ -d /opt/rbx-studio/node_modules ] && echo rbxStudio',
                'command -v gl-html-render >/dev/null && echo glHtmlRender',
                'command -v align-words >/dev/null && command -v tighten-pauses >/dev/null && command -v mix-audio >/dev/null && command -v qa-score >/dev/null && command -v verify-final >/dev/null && echo audioQaSuite',
                '[ -f /opt/sfx-library/credits.json ] && echo sfxLibrary',
                '[ -f /opt/3d-assets/sailor.glb ] && echo threeDAssets',
                '[ -f /opt/video-skills/INDEX.md ] && [ -f /opt/video-tools/CAPABILITIES.json ] && echo skillsLibrary',
            ].join('; ');
            const binProbe = await runQuick(
                'docker',
                ['run', '--rm', '--entrypoint', 'bash', SANDBOX_IMAGE, '-lc', probeScript],
                15000
            );
            const lines = new Set(binProbe.stdout.split(/\r?\n/).map((s) => s.trim()).filter(Boolean));
            binaries.ffmpeg = lines.has('ffmpeg');
            binaries.ffprobe = lines.has('ffprobe');
            binaries.chromium = lines.has('chromium');
            binaries.claude = lines.has('claude');
            binaries.agy = lines.has('agy');
            binaries.devin = lines.has('devin');
            binaries.codex = lines.has('codex');
            binaries.kilo = lines.has('kilo');
            binaries.copilot = lines.has('copilot');
            binaries.gemini = lines.has('gemini');
            binaries.opencode = lines.has('opencode');
            binaries.cline = lines.has('cline');
            binaries.goose = lines.has('goose');
            binaries.kiro = lines.has('kiro');
            binaries.qwen = lines.has('qwen');
            binaries.aider = lines.has('aider');
            binaries.vibe = lines.has('vibe');
            binaries.acli = lines.has('acli');
            binaries.runAgentCli = lines.has('runAgentCli');
            binaries.piperTts = lines.has('piperTts');
            binaries.whisper = lines.has('whisper');
            binaries.remotionTemplate = lines.has('remotion');
            binaries.threeJs = lines.has('threeJs');
            binaries.manim = lines.has('manim');
            binaries.moviepy = lines.has('moviepy');
            binaries.blender = lines.has('blender');
            binaries.rapier3d = lines.has('rapier3d');
            binaries.postprocessing = lines.has('postprocessing');
            binaries.toneJs = lines.has('toneJs');
            binaries.lottie = lines.has('lottie');
            binaries.r3fDrei = lines.has('r3fDrei');
            binaries.sfxSynth = lines.has('sfxSynth');
            binaries.autoEditor = lines.has('autoEditor');
            binaries.gsap = lines.has('gsap');
            binaries.hyperframes = lines.has('hyperframes');
            binaries.openverseFetch = lines.has('openverseFetch');
            binaries.rbxStudio = lines.has('rbxStudio');
            binaries.glHtmlRender = lines.has('glHtmlRender');
            binaries.audioQaSuite = lines.has('audioQaSuite');
            binaries.sfxLibrary = lines.has('sfxLibrary');
            binaries.threeDAssets = lines.has('threeDAssets');
            binaries.skillsLibrary = lines.has('skillsLibrary');

            if (!binaries.ffmpeg || !binaries.ffprobe) issues.push('ffmpeg/ffprobe missing inside sandbox');
            if (!binaries.chromium) issues.push('chromium missing inside sandbox');
            if (!binaries.claude && !binaries.agy && !binaries.devin) issues.push('Neither claude, agy, nor devin CLI is installed inside sandbox');
        }
    }

    const hostFfmpegBin = (process.env.FFMPEG_PATH || 'ffmpeg').trim() || 'ffmpeg';
    const hostFfmpegCheck = await runQuick(hostFfmpegBin, ['-version'], 5000);
    if (!hostFfmpegCheck.ok) {
        issues.push('host ffmpeg missing (required for fast HLS remux)');
    }

    const r2Configured = Boolean(
        (process.env.CLOUDFLARE_R2_ENDPOINT || process.env.R2_ENDPOINT || '').trim() &&
            (process.env.CLOUDFLARE_R2_BUCKET_NAME || process.env.R2_BUCKET_NAME || '').trim()
    );
    const vaultConfigured = Boolean((process.env.VIDEO_AGENT_VAULT_KEY || '').trim());
    if (!r2Configured) issues.push('R2 storage credentials missing');
    if (!vaultConfigured) issues.push('VIDEO_AGENT_VAULT_KEY missing');

    const freeMemoryMb = Math.round(os.freemem() / (1024 * 1024));
    const totalMemoryMb = Math.round(os.totalmem() / (1024 * 1024));
    if (totalMemoryMb < 3500) {
        issues.push(`Low host RAM (${totalMemoryMb} MB); 4-8 GB+ recommended for Chromium+FFmpeg renders`);
    }

    return {
        checkedAt: new Date().toISOString(),
        hostname: os.hostname(),
        status: issues.length === 0 ? 'ready' : 'degraded',
        dockerReady,
        sandboxImageReady,
        binaries,
        resources: {
            cpuCount: os.cpus().length,
            freeMemoryMb,
            totalMemoryMb,
            activeJobs,
            maxConcurrency,
        },
        r2Configured,
        vaultConfigured,
        issues,
    };
}

export async function reportWorkerHeartbeat(snapshot: WorkerHealthSnapshot): Promise<void> {
    const baseUrl = (process.env.BACKEND_INTERNAL_URL || '').trim().replace(/\/+$/, '');
    const secret = (process.env.RENDER_WORKER_SECRET || '').trim();
    if (!baseUrl || !secret) return;
    try {
        await fetch(`${baseUrl}/internal/video-agent/worker-heartbeat`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'x-render-worker-secret': secret,
            },
            body: JSON.stringify(snapshot),
        });
    } catch {
        // Non-fatal
    }
}
