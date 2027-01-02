export class VideoAgentGuardError extends Error {
    statusCode: number;
    code: string;
    constructor(statusCode: number, code: string, message: string) {
        super(message);
        this.name = 'VideoAgentGuardError';
        this.statusCode = statusCode;
        this.code = code;
    }
}

export const PIPER_VOICES = [
    { id: 'auto', label: 'Auto (Smart Script Language Match)', engine: 'auto' },
    { id: 'ryan', label: 'Ryan (Fast US Male)', engine: 'piper' },
    { id: 'amy', label: 'Amy (Fast US Female)', engine: 'piper' },
    { id: 'lessac', label: 'Lessac (Clean Narration)', engine: 'piper' },
    { id: 'rohan', label: 'Rohan (Hindi Devanagari Male)', engine: 'piper' },
    { id: 'pratham', label: 'Pratham (Hindi / Indian Male)', engine: 'piper' },
    { id: 'priyamvada', label: 'Priyamvada (Hindi / Indian Female)', engine: 'piper' },
    { id: 'edge_in_prabhat', label: 'Prabhat (Indian EN & Hinglish Male)', engine: 'edge' },
    { id: 'edge_in_neerja', label: 'Neerja (Indian EN & Hinglish Female)', engine: 'edge' },
    { id: 'edge_in_madhur', label: 'Madhur (Natural Hindi Male)', engine: 'edge' },
    { id: 'edge_in_swara', label: 'Swara (Natural Hindi Female)', engine: 'edge' },
    { id: 'edge_ur_asad', label: 'Asad (Natural Urdu Male)', engine: 'edge' },
    { id: 'edge_ur_uzma', label: 'Uzma (Natural Urdu Female)', engine: 'edge' },
] as const;

export const GEMINI_VOICES = [
    { id: 'gemini_in_kabir', label: 'Gemini · Kabir (Indian EN & Hinglish Male)', engine: 'gemini' },
    { id: 'gemini_in_ananya', label: 'Gemini · Ananya (Indian EN & Hinglish Female)', engine: 'gemini' },
    { id: 'gemini_in_aarav', label: 'Gemini · Aarav (Energetic Hinglish Creator)', engine: 'gemini' },
    { id: 'gemini_in_meera', label: 'Gemini · Meera (Hindi & Regional IN)', engine: 'gemini' },
    { id: 'gemini_kore', label: 'Gemini · Kore (Confident Studio)', engine: 'gemini' },
    { id: 'gemini_puck', label: 'Gemini · Puck (Upbeat Creator)', engine: 'gemini' },
    { id: 'gemini_charon', label: 'Gemini · Charon (Deep Informative)', engine: 'gemini' },
    { id: 'gemini_aoede', label: 'Gemini · Aoede (Warm Storytelling)', engine: 'gemini' },
    { id: 'gemini_fenrir', label: 'Gemini · Fenrir (High-Energy Hook)', engine: 'gemini' },
    { id: 'gemini_sulafat', label: 'Gemini · Sulafat (Friendly Explainer)', engine: 'gemini' },
] as const;

export const VOICE_CATALOG = [...GEMINI_VOICES, ...PIPER_VOICES] as const;
export const ALLOWED_VOICE_IDS: ReadonlySet<string> = new Set(VOICE_CATALOG.map((v) => v.id));

export const ALLOWED_UPSCALE_QUALITIES = ['hd_1080', 'uhd_2k'] as const;
export type VideoUpscaleQuality = (typeof ALLOWED_UPSCALE_QUALITIES)[number];

export const VIDEO_DURATION_MIN_SEC = 5;
export const VIDEO_DURATION_MAX_SEC = 180; // Up to 3 minutes max for AI Video Studio editing

export type AttachmentCategory = 'video' | 'image' | 'audio';

export const ATTACHMENT_LIMITS = {
    video: {
        maxFiles: 12,
        maxBytes: 500 * 1024 * 1024, // 500 MB max per compressed video asset (total batch capped at 1 GB)
        extensions: new Set(['.mp4', '.mov', '.webm', '.mkv', '.m4v', '.m3u8']),
        mimePrefixes: ['video/', 'application/vnd.apple.mpegurl', 'application/x-mpegurl'],
        label: 'Videos (MP4, MOV, WebM, MKV, M4V, HLS — up to 12 clips, 1 GB total)',
    },
    image: {
        maxFiles: 10,
        maxBytes: 2 * 1024 * 1024, // 2 MB per image
        extensions: new Set(['.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg', '.heic', '.heif']),
        mimePrefixes: ['image/'],
        label: 'Images (PNG, JPG, WebP, GIF, SVG — max 10 files, 2 MB each)',
    },
    audio: {
        maxFiles: 5,
        maxBytes: 10 * 1024 * 1024, // 10 MB per audio (supports full 5-min MP3/M4A/AAC voiceovers)
        extensions: new Set(['.mp3', '.wav', '.m4a', '.aac', '.ogg', '.flac', '.opus']),
        mimePrefixes: ['audio/', 'application/ogg'],
        label: 'Audio/Voice (MP3, WAV, M4A, AAC, OGG, FLAC, OPUS — max 5 files, 10 MB each)',
    },
} as const;

export const MAX_TOTAL_ATTACHMENTS = 24;
export const MAX_TOTAL_ATTACHMENT_BYTES = 1024 * 1024 * 1024; // 1 GB total batch cap

export interface ValidatedAttachment {
    key: string;
    url: string;
    category: AttachmentCategory;
    filename: string;
    mimeType: string;
    sizeBytes: number;
}

export function classifyAndValidateUpload(params: {
    filename: string;
    mimeType: string;
    sizeBytes: number;
    key?: string;
}): { category: AttachmentCategory; ext: string; safeFilename: string } {
    const rawName = String(params.filename || '').trim();
    const dot = rawName.lastIndexOf('.');
    let ext = dot >= 0 ? rawName.slice(dot).toLowerCase() : '';
    const mime = String(params.mimeType || '').toLowerCase().split(';')[0].trim();
    const keyStr = String(params.key || '').trim();
    const isLibraryKey = keyStr.startsWith('library-media/') || keyStr.startsWith('library-raw/');
    const isKnownExt = (candidate: string): boolean =>
        (['video', 'image', 'audio'] as AttachmentCategory[]).some((cat) =>
            ATTACHMENT_LIMITS[cat].extensions.has(candidate)
        );

    if (isLibraryKey && (!ext || !isKnownExt(ext))) {
        const keyDot = keyStr.lastIndexOf('.');
        const keyExt = keyDot >= 0 ? keyStr.slice(keyDot).toLowerCase() : '';
        if (keyExt === '.m3u8' || mime === 'application/vnd.apple.mpegurl' || mime === 'application/x-mpegurl' || mime.startsWith('video/')) {
            ext = keyExt === '.m3u8' ? '.m3u8' : (isKnownExt(keyExt) ? keyExt : '.mp4');
        } else if (mime.startsWith('image/')) {
            ext = isKnownExt(keyExt) ? keyExt : '.webp';
        } else if (mime.startsWith('audio/') || mime === 'application/ogg') {
            ext = isKnownExt(keyExt) ? keyExt : '.m4a';
        } else if (keyExt) {
            ext = keyExt;
        }
    }

    if (!ext) {
        throw new VideoAgentGuardError(400, 'UNSUPPORTED_FILE_TYPE', 'Uploaded file must have a valid extension.');
    }

    let matched: AttachmentCategory | null = null;
    for (const cat of ['video', 'image', 'audio'] as AttachmentCategory[]) {
        const rule = ATTACHMENT_LIMITS[cat];
        if (rule.extensions.has(ext)) {
            const mimeOk =
                !mime ||
                mime === 'application/octet-stream' ||
                rule.mimePrefixes.some((p) => mime.startsWith(p)) ||
                (cat === 'audio' && isLibraryKey && mime === 'application/mp4');
            if (!mimeOk) {
                throw new VideoAgentGuardError(
                    400,
                    'MIME_EXTENSION_MISMATCH',
                    `File "${rawName}" MIME type (${mime}) does not match extension ${ext}.`
                );
            }
            matched = cat;
            break;
        }
    }

    if (!matched) {
        throw new VideoAgentGuardError(
            400,
            'UNSUPPORTED_FILE_TYPE',
            `Unsupported file type "${ext}". Allowed: MP4/MOV/WebM/MKV/M4V/M3U8, PNG/JPG/WebP/GIF/SVG, MP3/WAV/M4A/AAC/OGG/FLAC/OPUS.`
        );
    }

    const rule = ATTACHMENT_LIMITS[matched];
    if (!Number.isFinite(params.sizeBytes) || params.sizeBytes <= 0) {
        throw new VideoAgentGuardError(400, 'EMPTY_FILE', `File "${rawName}" is empty.`);
    }
    if (params.sizeBytes > rule.maxBytes) {
        const maxMb = Math.round(rule.maxBytes / (1024 * 1024));
        throw new VideoAgentGuardError(
            413,
            'FILE_TOO_LARGE',
            `"${rawName}" exceeds the ${maxMb} MB limit for ${matched} files.`
        );
    }

    let safeFilename = rawName.replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 96) || `asset${ext}`;
    if (!safeFilename.toLowerCase().endsWith(ext)) {
        safeFilename = `${safeFilename.slice(0, 88)}${ext}`;
    }
    return { category: matched, ext, safeFilename };
}

const RECREATE_REFERENCE_RE =
    /\b(recreate|replicate|exact\s*same|clone|copy\s*(?:this|the)|mimic|rebuild|match\s*(?:animation|3d|effect|style)|same\s*3d|same\s*animation|like\s*this\s*video)\b/i;

export function applyRecreateReferenceIntent(
    prompt: string,
    instructions: Record<string, unknown>,
    sourceAssets?: unknown[],
): Record<string, unknown> {
    const hasAssets =
        (Array.isArray(sourceAssets) && sourceAssets.length > 0) ||
        (Array.isArray(instructions.sourceAssets) && instructions.sourceAssets.length > 0);
    if (!hasAssets || instructions.assetIntent || !RECREATE_REFERENCE_RE.test(prompt || '')) {
        return instructions;
    }
    const next: Record<string, unknown> = { ...instructions, assetIntent: 'recreate_reference' };
    const mode = String(next.inputMode || '').toLowerCase().trim();
    if (!mode || mode === 'video') {
        next.inputMode = 'script';
        const voiceMode = String(next.voiceMode || '').toLowerCase().trim();
        if (!voiceMode || voiceMode === 'original_audio') {
            next.voiceMode = 'ai_voice';
        }
    }
    return next;
}

export function validateJobInstructionsAndAssets(params: {
    userId: string;
    instructions?: Record<string, unknown>;
    sourceAssets?: unknown[];
}): { instructions: Record<string, unknown>; assets: ValidatedAttachment[] } {
    const raw = params.instructions && typeof params.instructions === 'object' ? { ...params.instructions } : {};

    const rawInputMode = raw.inputMode !== undefined ? String(raw.inputMode).toLowerCase().trim() : undefined;
    if (rawInputMode !== undefined && !['video', 'script', 'voice', 'audio'].includes(rawInputMode)) {
        throw new VideoAgentGuardError(
            400,
            'INVALID_INPUT_MODE',
            'inputMode must be video, script, or audio.'
        );
    }
    if (rawInputMode) {
        // Canonicalize UI "audio" alias to "voice" internally for seamless worker compatibility
        raw.inputMode = rawInputMode === 'audio' ? 'voice' : rawInputMode;
    }

    if (raw.renderMode !== undefined) {
        const rm = String(raw.renderMode).toLowerCase().trim();
        if (!['normal', '2d', '3d'].includes(rm)) {
            throw new VideoAgentGuardError(400, 'INVALID_RENDER_MODE', 'renderMode must be normal, 2d, or 3d.');
        }
        raw.renderMode = rm;
    }

    const rawDurVal = raw.durationSec;
    const rawDurationMode = raw.durationMode !== undefined ? String(raw.durationMode).toLowerCase().trim() : '';
    const isAutoDuration =
        rawDurationMode === 'auto' ||
        rawDurVal === undefined ||
        rawDurVal === null ||
        rawDurVal === '' ||
        String(rawDurVal).toLowerCase().trim() === 'auto';

    if (isAutoDuration) {
        delete raw.durationSec;
        delete raw.durationMinSec;
        delete raw.durationMaxSec;
        raw.durationMode = 'auto';
    } else {
        const rawDur = Number(rawDurVal);
        if (!Number.isFinite(rawDur) || rawDur < VIDEO_DURATION_MIN_SEC || rawDur > VIDEO_DURATION_MAX_SEC) {
            throw new VideoAgentGuardError(
                400,
                'INVALID_DURATION',
                `Video duration must be between ${VIDEO_DURATION_MIN_SEC} and ${VIDEO_DURATION_MAX_SEC} seconds (3 minutes max).`
            );
        }
        const rounded = Math.round(rawDur);
        raw.durationSec = rounded;
        raw.durationMode = 'flexible';
        // Allow AI pacing to trim 5-10s if concise or extend up to +20s, strictly within 3m (180s).
        raw.durationMinSec = Math.max(5, rounded - 10);
        raw.durationMaxSec = Math.min(VIDEO_DURATION_MAX_SEC, rounded + 30);
    }

    const voiceModeRaw =
        raw.inputMode === 'video'
            ? 'original_audio'
            : raw.inputMode === 'voice'
              ? 'custom_audio'
              : String(raw.voiceMode || 'ai_voice').toLowerCase();
    const voiceMode = voiceModeRaw;
    if (!['ai_voice', 'custom_audio', 'original_audio', 'silent'].includes(voiceMode)) {
        throw new VideoAgentGuardError(
            400,
            'INVALID_VOICE_MODE',
            'voiceMode must be ai_voice, custom_audio, original_audio, or silent.'
        );
    }
    raw.voiceMode = voiceMode;

    const voiceId = String(raw.voiceId || 'auto').toLowerCase().trim();
    if (!ALLOWED_VOICE_IDS.has(voiceId)) {
        throw new VideoAgentGuardError(
            400,
            'INVALID_VOICE_ID',
            `voiceId must be one of: ${Array.from(ALLOWED_VOICE_IDS).join(', ')}.`
        );
    }
    raw.voiceId = voiceId;
    if (raw.voiceStyle !== undefined) {
        raw.voiceStyle = String(raw.voiceStyle || '').trim().slice(0, 120);
    }

    // Studio Auto-Enhance, Upscale & Voice Denoise defaults to ON unless explicitly turned OFF by user
    const enhanceMedia = raw.enhanceMedia !== false;
    raw.enhanceMedia = enhanceMedia;
    raw.denoiseVoice = enhanceMedia ? raw.denoiseVoice !== false : false;
    raw.enhanceBeauty = enhanceMedia ? raw.enhanceBeauty !== false : false;
    // Auto Volume Stabilization (-14 LUFS) defaults to ON unless explicitly disabled by user
    raw.stabilizeVolume = raw.stabilizeVolume !== false;
    // Video optical-flow stabilization (Video mode only when requested by template)
    raw.stabilizeVideo = raw.inputMode === 'video' && raw.stabilizeVideo === true;

    const rawUpscale = String(raw.upscaleQuality || 'hd_1080').toLowerCase().trim();
    if (!['hd_1080', 'uhd_2k'].includes(rawUpscale)) {
        throw new VideoAgentGuardError(
            400,
            'INVALID_UPSCALE_QUALITY',
            'upscaleQuality must be hd_1080 or uhd_2k.'
        );
    }
    raw.upscaleQuality = rawUpscale;

    // Opt-in curated media & effects flags (strictly false / unchecked by default)
    raw.useStockImages = raw.useStockImages === true;
    raw.useBackgroundMusic = raw.useBackgroundMusic === true;
    raw.useSoundEffects = raw.useSoundEffects === true;
    raw.useVideoEffects = raw.useVideoEffects === true;
    // Brand Identity enforcement defaults to ON unless user explicitly unchecks it in Video Studio
    raw.useBrandIdentity = raw.useBrandIdentity !== false;

    // Speaking Character is permitted ONLY for script & voice modes (never video mode)
    if (raw.inputMode === 'video') {
        delete raw.speakingCharacterId;
        delete raw.speakingCharacter;
    } else if (raw.speakingCharacterId !== undefined) {
        const cleanCharId = String(raw.speakingCharacterId || '').trim();
        if (cleanCharId) {
            raw.speakingCharacterId = cleanCharId.slice(0, 80);
        } else {
            delete raw.speakingCharacterId;
        }
    }

    const expectedPrefixes = [
        `video-agent-uploads/${params.userId}/`,
        `library-media/${params.userId}/`,
        `library-raw/${params.userId}/`,
    ];
    const validated = validateAttachmentList({
        rawAssets: params.sourceAssets,
        expectedPrefix: expectedPrefixes[0],
        expectedPrefixes,
        maxCount: MAX_TOTAL_ATTACHMENTS,
        ownershipErrorCode: 'ATTACHMENT_OWNERSHIP_DENIED',
        ownershipErrorMessage: 'Attachment key does not belong to your private upload workspace.',
        enforcePerCategoryLimit: true,
    });

    if (validated.length > 0) {
        raw.sourceAssets = validated;
    }

    return { instructions: raw, assets: validated };
}

export function validateAttachmentList(params: {
    rawAssets?: unknown[];
    expectedPrefix: string;
    expectedPrefixes?: string[];
    maxCount?: number;
    ownershipErrorCode?: string;
    ownershipErrorMessage?: string;
    enforcePerCategoryLimit?: boolean;
}): ValidatedAttachment[] {
    const rawAssets = Array.isArray(params.rawAssets) ? params.rawAssets : [];
    const maxCount = params.maxCount ?? MAX_TOTAL_ATTACHMENTS;
    if (rawAssets.length > maxCount) {
        throw new VideoAgentGuardError(400, 'TOO_MANY_ATTACHMENTS', `Maximum ${maxCount} attachments allowed.`);
    }

    const allowedPrefixes = params.expectedPrefixes?.length ? params.expectedPrefixes : [params.expectedPrefix];
    const counts: Record<AttachmentCategory, number> = { video: 0, image: 0, audio: 0 };
    let totalBytes = 0;
    const validated: ValidatedAttachment[] = [];

    for (const item of rawAssets) {
        if (!item || typeof item !== 'object') {
            throw new VideoAgentGuardError(400, 'INVALID_ATTACHMENT', 'Invalid attachment entry.');
        }
        const obj = item as Record<string, unknown>;
        const key = String(obj.key || '').trim();
        const url = String(obj.url || '').trim();
        const filename = String(obj.filename || '').trim();
        const mimeType = String(obj.mimeType || '').trim();
        const sizeBytes = Number(obj.sizeBytes || 0);

        if (!allowedPrefixes.some((p) => key.startsWith(p)) || key.includes('..')) {
            throw new VideoAgentGuardError(
                403,
                params.ownershipErrorCode || 'ATTACHMENT_OWNERSHIP_DENIED',
                params.ownershipErrorMessage || 'Attachment key does not belong to your private upload workspace.'
            );
        }

        const { category, safeFilename } = classifyAndValidateUpload({ filename, mimeType, sizeBytes, key });
        counts[category] += 1;
        if (params.enforcePerCategoryLimit !== false && counts[category] > ATTACHMENT_LIMITS[category].maxFiles) {
            throw new VideoAgentGuardError(
                400,
                'ATTACHMENT_LIMIT_EXCEEDED',
                `Too many ${category} files (max ${ATTACHMENT_LIMITS[category].maxFiles}).`
            );
        }

        totalBytes += sizeBytes;
        if (totalBytes > MAX_TOTAL_ATTACHMENT_BYTES) {
            throw new VideoAgentGuardError(
                413,
                'TOTAL_ATTACHMENTS_TOO_LARGE',
                'Total attached media exceeds 1 GB (1024 MB) limit. Please remove or trim a clip.'
            );
        }

        validated.push({ key, url, category, filename: safeFilename, mimeType, sizeBytes });
    }

    return validated;
}

export function validateStyleReferenceAssets(params: {
    userId: string;
    rawAssets?: unknown[];
}): ValidatedAttachment[] {
    const allowed = [
        `video-agent-uploads/${params.userId}/`,
        `library-media/${params.userId}/`,
        `library-raw/${params.userId}/`,
    ];
    return validateAttachmentList({
        rawAssets: params.rawAssets,
        expectedPrefix: allowed[0],
        expectedPrefixes: allowed,
        maxCount: 6,
        ownershipErrorCode: 'STYLE_REFERENCE_OWNERSHIP_DENIED',
        ownershipErrorMessage: 'Style reference asset does not belong to your account.',
        enforcePerCategoryLimit: false,
    });
}

const FORBIDDEN_SYSTEM_PATTERNS: Array<{ pattern: RegExp; reason: string }> = [
    {
        pattern: /\b(apt-get|apt\s+install|apk\s+add|yum\s+install|dnf\s+install|brew\s+install|pip3?\s+install|npm\s+install\s+-g|pnpm\s+add\s+-g|yarn\s+global\s+add)\b/i,
        reason: 'Installing system packages or global CLI tools is not permitted.',
    },
    {
        pattern: /(\|\s*(ba)?sh\b|curl\s+[^\n]*\|\s*(ba)?sh|wget\s+[^\n]*\|\s*(ba)?sh)/i,
        reason: 'Remote script execution pipes are not permitted.',
    },
    {
        pattern: /\b(sudo|su\s+-|chmod\s+[0-7]*7|chown|systemctl|service\s+\w+\s+(start|stop|restart)|crontab|useradd|usermod|passwd)\b/i,
        reason: 'System administration commands are not permitted.',
    },
    {
        pattern: /(\/etc\/passwd|\/etc\/shadow|\/var\/run\/docker\.sock|docker\s+(run|exec|ps|images|rm|build)|kubectl|169\.254\.169\.254)/i,
        reason: 'Accessing host files, container sockets, or cloud metadata endpoints is not permitted.',
    },
    {
        pattern: /\b(process\.env|printenv|DATABASE_URL|DIRECT_URL|VIDEO_AGENT_VAULT_KEY|RENDER_WORKER_SECRET|R2_SECRET_KEY|CLOUDFLARE_R2_SECRET_ACCESS_KEY|AWS_SECRET_ACCESS_KEY|JWT_SECRET|JWT_ACCESS_SECRET)\b/i,
        reason: 'Reading environment secrets or server credentials is not permitted.',
    },
    {
        pattern: /\b(rm\s+-rf\s+\/|mkfs|dd\s+if=|\/dev\/tcp|nc\s+-e|reverse\s+shell|ssh\s+-i)\b/i,
        reason: 'Destructive or network-tunneling commands are not permitted.',
    },
];

const SERVER_FILE_MUTATION_PATTERN =
    /\b(write|create|add|edit|modify|delete|append|overwrite)\s+(a\s+)?(new\s+)?(file|script|config|route|endpoint|server|cron|daemon)\s+(in|on|to)\s+(the\s+)?(server|system|host|backend|\/etc|\/usr|\/var|\/opt|\/root)\b/i;

const VIDEO_INTENT_HINTS =
    /\b(video|2d|3d|animat|motion|reel|short|youtube|instagram|facebook|linkedin|tiktok|explainer|story|script|scene|hook|caption|subtitle|title|chart|graph|diagram|slide|intro|outro|promo|ad|commercial|typography|kinetic|visual|character|voice|narrat|audio|music|sfx|edit|render|remotion|brand|product|saas|tutorial|demo|cta|comparison|timeline|frame|seconds?|sec|mins?|minute|bigger|smaller|color|font|faster|slower|brighter|darker|upscale|enhance|denoise|clarity|beauty)\b/i;

/**
 * Validates that a user prompt (or revision instruction) is strictly about
 * creating/editing 2D videos and never attempts server tampering or package installs.
 */
export function assertVideoOnlyPrompt(
    rawPrompt: string,
    opts?: { isRevision?: boolean; hasConfigChanges?: boolean }
): string {
    const prompt = String(rawPrompt || '').trim();
    const minLen = opts?.isRevision && opts?.hasConfigChanges ? 3 : 5;
    if (prompt.length < minLen) {
        throw new VideoAgentGuardError(400, 'INVALID_PROMPT', 'Please describe the 2D animation video you want to create.');
    }
    if (prompt.length > 8000) {
        throw new VideoAgentGuardError(400, 'PROMPT_TOO_LONG', 'Prompt must be 8,000 characters or fewer.');
    }

    for (const rule of FORBIDDEN_SYSTEM_PATTERNS) {
        if (rule.pattern.test(prompt)) {
            throw new VideoAgentGuardError(
                400,
                'PROMPT_POLICY_VIOLATION',
                `Video prompt rejected: ${rule.reason} Only 2D video creation requests are allowed.`
            );
        }
    }

    if (SERVER_FILE_MUTATION_PATTERN.test(prompt)) {
        throw new VideoAgentGuardError(
            400,
            'PROMPT_POLICY_VIOLATION',
            'Prompts cannot create or modify files on the host server. Describe the 2D video you want to build instead.'
        );
    }

    // For fresh prompts, ensure there is actual video/creative intent (revisions may be short tweaks like "make title larger")
    if (!opts?.isRevision && prompt.split(/\s+/).length >= 3 && !VIDEO_INTENT_HINTS.test(prompt)) {
        // Still allow general creative topics if they don't look like raw shell/code exploits,
        // by wrapping or checking obvious non-video admin requests.
        if (/\b(hack|exploit|scan\s+ports|ssh|database\s+dump|sql\s+injection|install|server\s+setup|deploy)\b/i.test(prompt)) {
            throw new VideoAgentGuardError(
                400,
                'PROMPT_POLICY_VIOLATION',
                'This workspace only generates 2D animated videos. Please describe the video topic, style, or script.'
            );
        }
    }

    return prompt;
}

/**
 * Validates user-authored custom skill markdown so users cannot inject
 * package installation or server-tampering instructions into custom skills.
 */
export function assertSafeSkillInstructions(rawInstructions: string): string {
    const text = String(rawInstructions || '').trim();
    for (const rule of FORBIDDEN_SYSTEM_PATTERNS) {
        if (rule.pattern.test(text)) {
            throw new VideoAgentGuardError(
                400,
                'SKILL_POLICY_VIOLATION',
                `Custom skill rejected: ${rule.reason}`
            );
        }
    }
    if (SERVER_FILE_MUTATION_PATTERN.test(text)) {
        throw new VideoAgentGuardError(
            400,
            'SKILL_POLICY_VIOLATION',
            'Custom skills may only describe video design, pacing, scripting, audio, or visual styling rules.'
        );
    }
    return text;
}
