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
    /\b(video|2d|3d|animat|motion|reel|short|youtube|instagram|facebook|linkedin|tiktok|explainer|story|script|scene|hook|caption|subtitle|title|chart|graph|diagram|slide|intro|outro|promo|ad|commercial|typography|kinetic|visual|character|voice|narrat|audio|music|sfx|edit|render|remotion|brand|product|saas|tutorial|demo|cta|comparison|timeline|frame|seconds?|sec|mins?|minute|bigger|smaller|color|font|faster|slower|brighter|darker)\b/i;

/**
 * Validates that a user prompt (or revision instruction) is strictly about
 * creating/editing 2D videos and never attempts server tampering or package installs.
 */
export function assertVideoOnlyPrompt(rawPrompt: string, opts?: { isRevision?: boolean }): string {
    const prompt = String(rawPrompt || '').trim();
    if (prompt.length < 5) {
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
