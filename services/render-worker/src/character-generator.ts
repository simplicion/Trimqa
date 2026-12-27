import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { AgentProviderId, getProviderDisplayName, providerPriorityRank } from './adapters/types';
import { parseWorkerQuotaError } from './quota-parser';
import { uploadArtifactToR2 } from './r2-uploader';
import { SANDBOX_IMAGE, getAdapter, runDockerContainer } from './sandbox-runner';
import { decryptCredentialBundle, encryptCredentialBundle } from './vault';

const POLL_INTERVAL_MS = Math.max(800, Number(process.env.CHAR_GEN_POLL_INTERVAL_MS || 2000));
const CHAR_GEN_TIMEOUT_MS = Math.max(60_000, Number(process.env.CHAR_GEN_TIMEOUT_MS || 4 * 60 * 1000));
const STALE_RUNNING_MS = 6 * 60 * 1000;
const MAX_CONCURRENT_CHAR_GEN = Math.max(1, Number(process.env.MAX_CONCURRENT_CHAR_GEN || 2));

let activeCharGens = 0;

function isAccountQuotaActivelyExhausted(
    acc: { quotaExhaustedAt?: Date | string | null; quotaResetAt?: Date | string | null } | null | undefined,
    now: Date = new Date()
): boolean {
    if (!acc || !acc.quotaExhaustedAt) return false;
    if (!acc.quotaResetAt) return true;
    const resetMs = new Date(acc.quotaResetAt).getTime();
    return Number.isFinite(resetMs) && resetMs > now.getTime();
}

export function pickCharacterFallbackAccount(
    accounts: any[],
    excludedAccountIds: Set<string>,
    now: Date = new Date()
): any | null {
    const eligible = (accounts || []).filter(
        (a) =>
            a &&
            a.status === 'CONNECTED' &&
            !excludedAccountIds.has(String(a.id)) &&
            !isAccountQuotaActivelyExhausted(a, now)
    );
    if (eligible.length === 0) return null;
    eligible.sort((a, b) => {
        const aNever = !a.quotaExhaustedAt ? 0 : 1;
        const bNever = !b.quotaExhaustedAt ? 0 : 1;
        if (aNever !== bNever) return aNever - bNever;
        if (Boolean(a.isDefault) !== Boolean(b.isDefault)) return a.isDefault ? -1 : 1;
        return providerPriorityRank(String(a.provider)) - providerPriorityRank(String(b.provider));
    });
    return eligible[0];
}

function buildGenerateCharacterShellScript(): string {
    return `#!/usr/bin/env bash
set -euo pipefail

mkdir -p /workspace/project/src/lib /workspace/out /tmp/remotion-webpack-cache /tmp/.cache
export XDG_CACHE_HOME="/tmp/.cache"
export npm_config_cache="/tmp/.npm"

if [ ! -f /workspace/project/package.json ] && [ -d /opt/template-remotion ]; then
  cp -rn /opt/template-remotion/package.json /opt/template-remotion/tsconfig.json /opt/template-remotion/remotion.config.ts /opt/template-remotion/src /workspace/project/
fi
if [ -f /opt/template-remotion/remotion.config.ts ]; then
  cp -f /opt/template-remotion/remotion.config.ts /workspace/project/remotion.config.ts
fi
if [ -d /opt/template-remotion/node_modules ] && [ ! -e /workspace/project/node_modules ]; then
  ln -s /opt/template-remotion/node_modules /workspace/project/node_modules
fi

cd /workspace/project
PROMPT_FILE="/workspace/character_prompt.txt"
cat <<'EOF' > "$PROMPT_FILE"
You are designing and coding a reusable 2D animated Speaking Character component in Remotion + React SVG inside /workspace/project.
Read /workspace/CHAR_REQUEST.json carefully for:
- \`descriptionPrompt\` (appearance, gender, face, hairstyle, outfit, colors, accessories, vibe)
- \`mode\` (\`create\` or \`edit\`)
- \`existingCharacterCode\` (if \`edit\`, update and preserve continuity of this existing component!)

STRICT DELIVERABLES:
1. Create or update \`/workspace/project/src/lib/CustomCharacter.tsx\`:
   - Must export:
     \`export interface CustomCharacterProps { frame: number; fps: number; isSpeaking?: boolean; captions?: Array<{ word: string; start: number; end: number }>; excited?: boolean; size?: number; nameLabel?: string; }\`
     \`export const CustomCharacter: React.FC<CustomCharacterProps>\`
     \`export default CustomCharacter;\`
   - Render a richly illustrated, distinctive 2D waist-up/bust SVG character faithful to every detail in \`descriptionPrompt\` (accurate gender silhouette, hair, eyes, eyebrows, nose, outfit layers, props/accessories, expressive shading/highlights, crisp dark ink outlines).
   - Animate frame-locked blinking, gentle breathing bob, expressive hand gesture, and synchronized lip-sync mouth movement using \`captions\` / \`isSpeaking\`.
   - HEADLESS SPEED GUARDRAIL: Do NOT use CSS \`filter: blur(...)\`, \`backdropFilter: blur(...)\`, heavy \`boxShadow\` blurs (>10px), or repeating radial-gradient CSS dot patterns. Use crisp SVG shapes and gradients only.

2. Create \`/workspace/project/src/CharPreviewRoot.tsx\` that registers \`<Composition id="CharPreview" width={768} height={768} fps={30} durationInFrames={30} ... />\` rendering \`<CustomCharacter frame={frame} fps={30} isSpeaking={false} size={768} />\` centered cleanly in its square canvas, AND render frame 12:
   \`npx tsc --noEmit\`
   \`npx remotion still src/CharPreviewRoot.tsx CharPreview /workspace/out/character_preview.png --frame=12 --gl=swiftshader --log=error\`

3. Write \`/workspace/out/character_meta.json\` with valid JSON:
   {
     "suggestedName": "Short 2-3 Word Character Name",
     "visualSpecJson": {
       "archetype": "chibi_creator | studio_founder | minimal_mascot | cartoon_expert",
       "headShape": "round | oval | square",
       "skinTone": "#RRGGBB",
       "hairStyle": "spiky | short_parted | curly | bob | bald | ponytail",
       "hairColor": "#RRGGBB",
       "outfitStyle": "hoodie | blazer | tshirt | sweater",
       "outfitColor": "#RRGGBB",
       "accentColor": "#RRGGBB",
       "bgColor": "#RRGGBB",
       "glasses": "none | round | square",
       "headphones": true,
       "beard": "none | stubble | short_beard",
       "expression": "friendly | confident | excited | thoughtful"
     }
   }

Before exiting, verify both \`/workspace/project/src/lib/CustomCharacter.tsx\` and \`/workspace/out/character_preview.png\` exist and \`npx tsc --noEmit\` passes with exit code 0.
EOF

AGENT_EXIT=0
set +e
export CI=true
export NO_COLOR=1
export TERM=dumb
case "\${AGENT_PROVIDER:-}" in
  CLAUDE_CODE)
    claude --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  ANTIGRAVITY)
    agy --no-server --dangerously-skip-permissions -p "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  DEVIN)
    devin --permission-mode dangerous --respect-workspace-trust false -p "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  CODEX_CLI)
    codex exec --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  KILO_CODE)
    kilo run --auto "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  GITHUB_COPILOT)
    copilot -p "$(cat "$PROMPT_FILE")" --allow-all-tools </dev/null
    AGENT_EXIT=$?
    ;;
  GEMINI_CLI)
    mkdir -p "\${HOME:-/home/renderuser}/.gemini"
    if [ ! -f "\${HOME:-/home/renderuser}/.gemini/trustedFolders.json" ]; then
      printf '{"/workspace/project":"TRUST_FOLDER"}\\n' > "\${HOME:-/home/renderuser}/.gemini/trustedFolders.json"
    fi
    gemini -p "$(cat "$PROMPT_FILE")" --approval-mode=yolo </dev/null
    AGENT_EXIT=$?
    ;;
  OPENCODE)
    opencode run --auto "$(cat "$PROMPT_FILE")" </dev/null
    AGENT_EXIT=$?
    ;;
  MISTRAL_VIBE)
    vibe --prompt "$(cat "$PROMPT_FILE")" --yolo </dev/null
    AGENT_EXIT=$?
    ;;
  *)
    echo "ERROR: Unsupported AGENT_PROVIDER=\${AGENT_PROVIDER:-unset}" >&2
    AGENT_EXIT=2
    ;;
esac
set -e

if [ "$AGENT_EXIT" -ne 0 ]; then
  exit "$AGENT_EXIT"
fi

if [ ! -s /workspace/project/src/lib/CustomCharacter.tsx ]; then
  echo "ERROR: CLI agent did not produce src/lib/CustomCharacter.tsx" >&2
  exit 3
fi

if [ ! -s /workspace/project/src/CharPreviewRoot.tsx ]; then
cat <<'PREV' > /workspace/project/src/CharPreviewRoot.tsx
import React from 'react';
import { Composition, registerRoot, useCurrentFrame, useVideoConfig } from 'remotion';
import { CustomCharacter } from './lib/CustomCharacter';

const CharPreviewComp: React.FC = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  return (
    <div style={{ width: '100%', height: '100%', display: 'flex', alignItems: 'center', justifyContent: 'center', background: '#111827' }}>
      <CustomCharacter frame={frame} fps={fps} isSpeaking={false} size={768} />
    </div>
  );
};

export const CharPreviewRoot: React.FC = () => (
  <Composition id="CharPreview" component={CharPreviewComp} durationInFrames={30} fps={30} width={768} height={768} />
);

registerRoot(CharPreviewRoot);
PREV
fi

npx tsc --noEmit

if [ ! -s /workspace/out/character_preview.png ]; then
  npx remotion still src/CharPreviewRoot.tsx CharPreview /workspace/out/character_preview.png --frame=12 --gl=swiftshader --log=error
fi

if [ ! -s /workspace/out/character_preview.png ]; then
  echo "ERROR: character_preview.png was not generated." >&2
  exit 4
fi
`;
}

async function runSingleCliAttempt(params: {
    session: any;
    account: any;
    existingCharacter: any | null;
    onProgress: (msg: string) => Promise<void>;
}): Promise<{
    suggestedName: string;
    visualSpecJson: Record<string, any>;
    characterCode: string;
    previewPngBuffer: Buffer;
    updatedCredentialBundle?: { encrypted: string; keyId: string } | null;
}> {
    const { session, account, existingCharacter } = params;
    if (!account.credentialBundleEnc) {
        throw new Error('AGENT_CREDENTIAL_MISSING: Connected CLI account has no encrypted credentials.');
    }

    const baseDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), `trimqa-chargen-${session.id}-`));
    const workspaceDir = path.join(baseDir, 'workspace');
    const projectDir = path.join(workspaceDir, 'project');
    const projectLibDir = path.join(projectDir, 'src', 'lib');
    const outDir = path.join(workspaceDir, 'out');
    const homeDir = path.join(baseDir, 'home');

    try {
        await fs.promises.mkdir(projectLibDir, { recursive: true, mode: 0o700 });
        await fs.promises.mkdir(outDir, { recursive: true, mode: 0o700 });
        await fs.promises.mkdir(homeDir, { recursive: true, mode: 0o700 });

        const aad = { userId: String(session.userId), provider: String(account.provider) };
        const bundle = decryptCredentialBundle(account.credentialBundleEnc, aad);
        const adapter = getAdapter(account.provider as AgentProviderId);
        const credMaterial = await adapter.prepareCredentials(homeDir, bundle, account.authMode);

        const existingCode = existingCharacter?.characterCode ? String(existingCharacter.characterCode) : '';
        if (existingCode.trim().length > 0) {
            await fs.promises.writeFile(path.join(projectLibDir, 'CustomCharacter.tsx'), `${existingCode}\n`, 'utf8');
        }

        await fs.promises.writeFile(
            path.join(workspaceDir, 'CHAR_REQUEST.json'),
            JSON.stringify(
                {
                    descriptionPrompt: String(session.descriptionPrompt || ''),
                    mode: existingCode.trim().length > 0 ? 'edit' : 'create',
                    existingCharacterName: existingCharacter?.name || null,
                    existingCharacterCode: existingCode.trim().length > 0 ? existingCode : null,
                    existingVisualSpec: existingCharacter?.visualSpecJson || null,
                },
                null,
                2
            ),
            'utf8'
        );

        const scriptPath = path.join(workspaceDir, 'generate-character.sh');
        await fs.promises.writeFile(scriptPath, buildGenerateCharacterShellScript(), { mode: 0o755 });

        const uid = typeof process.getuid === 'function' ? process.getuid() : 1000;
        const gid = typeof process.getgid === 'function' ? process.getgid() : 1000;
        const containerName = `trimqa-char-${String(session.id).slice(0, 10)}-${Date.now().toString(36)}`;
        const dockerArgs: string[] = [
            'run',
            '--rm',
            '--user', `${uid}:${gid}`,
            '--name', containerName,
            '--label', `trimqa.charSessionId=${session.id}`,
            '--entrypoint', '/bin/bash',
            '--cpus', process.env.RENDER_SANDBOX_CPUS || '4',
            '--memory', process.env.CHAR_GEN_SANDBOX_MEMORY || '3500m',
            '--shm-size=1g',
            '--pids-limit', '1024',
            '--read-only',
            '--cap-drop=ALL',
            '--tmpfs', '/tmp:rw,noexec,nosuid,size=1024m',
            '--security-opt', 'no-new-privileges',
            '-v', `${workspaceDir}:/workspace`,
            '-v', `${homeDir}:/home/renderuser`,
            '-e', `SESSION_ID=${session.id}`,
        ];
        for (const [k, v] of Object.entries(credMaterial.env)) {
            dockerArgs.push('-e', `${k}=${v}`);
        }
        dockerArgs.push(SANDBOX_IMAGE, '/workspace/generate-character.sh');

        await params.onProgress(`Building character code & preview with ${getProviderDisplayName(account.provider)}...`);
        const res = await runDockerContainer(dockerArgs, CHAR_GEN_TIMEOUT_MS, containerName, outDir);

        let updatedCredentialBundle: { encrypted: string; keyId: string } | null = null;
        const refreshed = await credMaterial.captureUpdatedBundle(homeDir, bundle).catch(() => null);
        if (refreshed) {
            updatedCredentialBundle = encryptCredentialBundle(refreshed, aad);
        }

        if (res.code !== 0) {
            const err: any = new Error(
                res.code === 124
                    ? `CLI character generation timed out (${getProviderDisplayName(account.provider)}).`
                    : `CLI character generation exited with code ${res.code}.`
            );
            err.logs = res.logs;
            err.exitCode = res.code;
            err.updatedCredentialBundle = updatedCredentialBundle;
            throw err;
        }

        const characterCode = await fs.promises.readFile(path.join(projectLibDir, 'CustomCharacter.tsx'), 'utf8');
        const previewPngBuffer = await fs.promises.readFile(path.join(outDir, 'character_preview.png'));
        let meta: Record<string, any> = {};
        try {
            const metaRaw = await fs.promises.readFile(path.join(outDir, 'character_meta.json'), 'utf8');
            meta = JSON.parse(metaRaw);
        } catch {
            meta = {};
        }

        return {
            suggestedName:
                typeof meta.suggestedName === 'string' && meta.suggestedName.trim().length >= 2
                    ? meta.suggestedName.trim().slice(0, 40)
                    : String(existingCharacter?.name || 'Custom Host'),
            visualSpecJson:
                meta.visualSpecJson && typeof meta.visualSpecJson === 'object'
                    ? (meta.visualSpecJson as Record<string, any>)
                    : {},
            characterCode: characterCode.trim(),
            previewPngBuffer,
            updatedCredentialBundle,
        };
    } finally {
        await fs.promises.rm(baseDir, { recursive: true, force: true }).catch(() => {});
    }
}

async function processCharacterSession(prisma: any, session: any): Promise<void> {
    activeCharGens++;
    const now = new Date();
    const excludedIds = new Set<string>();
    try {
        const scopedProjectId = String(session.projectId || '').trim();
        let existingCharacter: any | null = null;
        if (session.existingCharacterId) {
            existingCharacter = await prisma.videoAgentCharacter
                .findFirst({
                    where: {
                        id: String(session.existingCharacterId),
                        userId: String(session.userId),
                        projectId: scopedProjectId,
                    },
                })
                .catch(() => null);
        }

        const projectAccounts: any[] =
            (await prisma.userVideoAgentAccount
                .findMany({
                    where: {
                        userId: String(session.userId),
                        projectId: scopedProjectId,
                        status: 'CONNECTED',
                    },
                })
                .catch(() => [])) || [];

        let candidate =
            (session.agentAccountId && projectAccounts.find((a) => String(a.id) === String(session.agentAccountId))) ||
            pickCharacterFallbackAccount(projectAccounts, excludedIds, now);

        while (candidate) {
            try {
                await prisma.videoAgentCharacterSession.updateMany({
                    where: { id: session.id },
                    data: {
                        provider: candidate.provider,
                        agentAccountId: candidate.id,
                        progressMessage: `Generating character with ${getProviderDisplayName(candidate.provider)}...`,
                    },
                });

                const out = await runSingleCliAttempt({
                    session,
                    account: candidate,
                    existingCharacter,
                    onProgress: async (msg) => {
                        await prisma.videoAgentCharacterSession
                            .updateMany({
                                where: { id: session.id },
                                data: { progressMessage: msg },
                            })
                            .catch(() => {});
                    },
                });

                if (out.updatedCredentialBundle) {
                    await prisma.userVideoAgentAccount
                        .update({
                            where: { id: candidate.id },
                            data: {
                                credentialBundleEnc: out.updatedCredentialBundle.encrypted,
                                credentialKeyId: out.updatedCredentialBundle.keyId,
                                lastUsedAt: new Date(),
                            },
                        })
                        .catch(() => {});
                }

                const key = `video-agent-characters/${session.userId}/${scopedProjectId || 'default'}/${crypto.randomUUID()}.png`;
                const tmpPng = path.join(os.tmpdir(), `char-upload-${crypto.randomUUID()}.png`);
                await fs.promises.writeFile(tmpPng, out.previewPngBuffer);
                let uploadedUrl = '';
                try {
                    const uploaded = await uploadArtifactToR2(tmpPng, key, 'image/png');
                    uploadedUrl = uploaded.url;
                } finally {
                    await fs.promises.rm(tmpPng, { force: true }).catch(() => {});
                }

                await prisma.videoAgentCharacterSession.updateMany({
                    where: { id: session.id },
                    data: {
                        status: 'ready',
                        provider: candidate.provider,
                        agentAccountId: candidate.id,
                        suggestedName: out.suggestedName,
                        visualSpecJson: out.visualSpecJson,
                        characterCode: out.characterCode,
                        previewImageKey: key,
                        previewImageUrl: uploadedUrl,
                        progressMessage: `Generated with ${getProviderDisplayName(candidate.provider)}`,
                        errorMessage: null,
                    },
                });
                return;
            } catch (err: any) {
                if (err?.updatedCredentialBundle) {
                    await prisma.userVideoAgentAccount
                        .update({
                            where: { id: candidate.id },
                            data: {
                                credentialBundleEnc: err.updatedCredentialBundle.encrypted,
                                credentialKeyId: err.updatedCredentialBundle.keyId,
                                lastUsedAt: new Date(),
                            },
                        })
                        .catch(() => {});
                }

                const logs = String(err?.logs || err?.message || '');
                const quota = parseWorkerQuotaError(logs);
                excludedIds.add(String(candidate.id));

                if (quota.isQuotaError) {
                    const quotaMsg = `${getProviderDisplayName(candidate.provider)} credits exhausted${quota.humanWaitLabel ? ` (resets in ${quota.humanWaitLabel})` : ''}.`;
                    await prisma.userVideoAgentAccount
                        .update({
                            where: { id: candidate.id },
                            data: {
                                quotaExhaustedAt: new Date(),
                                quotaResetAt: quota.resetAt ?? null,
                                lastQuotaMessage: quotaMsg,
                                lastError: quotaMsg,
                            },
                        })
                        .catch(() => {});
                    const nextCandidate = pickCharacterFallbackAccount(projectAccounts, excludedIds, new Date());
                    if (nextCandidate) {
                        candidate = nextCandidate;
                        continue;
                    }
                    throw new Error(
                        `${quotaMsg} No healthy fallback CLI engine available in this project.`
                    );
                }

                const nextCandidate = pickCharacterFallbackAccount(projectAccounts, excludedIds, new Date());
                if (nextCandidate) {
                    candidate = nextCandidate;
                    continue;
                }
                throw err;
            }
        }

        throw new Error('AGENT_NOT_CONNECTED: No connected CLI engine found in this project.');
    } catch (err: any) {
        const msg = String(err?.message || 'Character generation failed.').slice(0, 600);
        await prisma.videoAgentCharacterSession
            .updateMany({
                where: { id: session.id },
                data: {
                    status: 'failed',
                    progressMessage: 'Generation failed',
                    errorMessage: msg,
                },
            })
            .catch(() => {});
    } finally {
        activeCharGens = Math.max(0, activeCharGens - 1);
    }
}

export function startCharacterGenerationWorker(prisma: any): NodeJS.Timeout {
    let ticking = false;
    const tick = async () => {
        if (ticking || activeCharGens >= MAX_CONCURRENT_CHAR_GEN) return;
        ticking = true;
        try {
            // Reclaim stale sessions left in running longer than STALE_RUNNING_MS
            const staleCutoff = new Date(Date.now() - STALE_RUNNING_MS);
            await prisma.videoAgentCharacterSession
                ?.updateMany?.({
                    where: { status: 'running', updatedAt: { lt: staleCutoff } },
                    data: {
                        status: 'failed',
                        progressMessage: 'Generation timed out',
                        errorMessage: 'Character generation timed out. Please retry.',
                    },
                })
                .catch(() => {});

            while (activeCharGens < MAX_CONCURRENT_CHAR_GEN) {
                const candidate = await prisma.videoAgentCharacterSession
                    ?.findFirst?.({
                        where: { status: 'queued', expiresAt: { gt: new Date() } },
                        orderBy: { createdAt: 'asc' },
                    })
                    .catch(() => null);
                if (!candidate) break;

                const claimed = await prisma.videoAgentCharacterSession.updateMany({
                    where: { id: candidate.id, status: 'queued' },
                    data: {
                        status: 'running',
                        progressMessage: `Preparing ${getProviderDisplayName(candidate.provider)} sandbox...`,
                    },
                });
                if (Number(claimed?.count || 0) === 0) continue;

                void processCharacterSession(prisma, candidate);
            }
        } catch (err: any) {
            console.warn('[character-generator] poll error:', err?.message || err);
        } finally {
            ticking = false;
        }
    };

    return setInterval(() => void tick(), POLL_INTERVAL_MS);
}
