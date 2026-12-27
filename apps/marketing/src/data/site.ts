export const SITE = {
  brand: 'Trimqa',
  tagline: 'One Mobile Creator Studio Instead of Six Creator Apps',
  legalEntity: 'Simplicion Private Limited',
  email: 'simplicion.com@gmail.com',
  appId: 'com.workspace180.social_studio_mobile',
  playStoreUrl: 'https://play.google.com/store/apps/details?id=com.workspace180.social_studio_mobile',
  privacyReferenceUrl: 'https://simplicion.com/trimqa/privacy',
  termsReferenceUrl: 'https://simplicion.com/trimqa/terms',
  productHuntBadge: 'Launching on Product Hunt · Trimqa AI Social Studio',
  productHuntUrl: 'https://www.producthunt.com/',
  pricing: {
    inrMonthly: 1499,
    currency: 'INR',
    displayPrice: '₹1,499',
    dailyEquivalent: '~₹50/day',
    trialDays: 3,
    maxProjects: 2,
    pizzaAnalogy: 'Less than 3 pizzas a month',
  },
  channels: ['YouTube', 'Instagram', 'Facebook', 'LinkedIn'],
  cliEnginesCount: 9,
} as const;

export interface BlogPostEntry {
  slug: string;
  title: string;
  description: string;
  quickAnswer: string;
  publishedAt: string;
  updatedAt: string;
  category: string;
  readTime: string;
  author: string;
  authorRole: string;
  sections: Array<{
    heading: string;
    paragraphs: string[];
    bullets?: string[];
  }>;
}

export const CORE_VALUE_PILLARS = [
  {
    id: 'ai-2d-studio',
    badge: 'AI 2D Motion Studio',
    title: 'Turn scripts, clips, or voice into 2D animations',
    description:
      'Upload up to 12 video clips (1 GB batch), paste a script, or drop voiceover audio. Connect up to 9 AI CLI engines with automatic credit failover plus 1080p/2K upscaling and noise cleanup.',
  },
  {
    id: 'shoot-and-edit',
    badge: 'Shoot + Pro Editor',
    title: 'Film with a teleprompter and cut on one timeline',
    description:
      'Record confidently with an on-screen teleprompter, trim and speed-ramp multi-track timelines, style 52 word-level Whisper caption templates, and master clean -14 LUFS voice audio.',
  },
  {
    id: 'projects-and-publish',
    badge: '2 Projects · Multi-Channel',
    title: 'Keep two creator brands completely isolated',
    description:
      'Run up to 2 separate project workspaces per account—each with its own YouTube, Instagram, Facebook, and LinkedIn connections, calendars, styles, and engagement inbox.',
  },
] as const;

export const REPLACED_TOOLS = [
  { job: 'Teleprompter recording app', separateCost: 'Separate subscription & file exports', trimqa: 'Built-in teleprompter shoot camera' },
  { job: '2D animation freelancer / motion tool', separateCost: 'Desktop timeline + per-clip cost', trimqa: 'AI 2D Motion Studio (Video / Script / Voice)' },
  { job: 'Word-level subtitle generator', separateCost: 'Extra monthly caption tool limit', trimqa: '52 caption templates + Whisper alignment' },
  { job: 'Voice denoiser & leveler', separateCost: 'Manual audio export & cleanup', trimqa: 'DeepFilterNet3 noise clean & volume stabilize' },
  { job: 'Multi-channel scheduler & inbox', separateCost: 'Per-channel agency seat pricing', trimqa: 'Calendar Auto-Post & Engagement across 2 Projects' },
] as const;

export const HOME_FAQS = [
  {
    q: 'What does Trimqa actually replace for a solo creator?',
    a: 'Trimqa replaces fragmented mobile recording, teleprompter, word-level captioning, audio cleaning, 2D motion rendering, content calendar scheduling, and comment/DM workflows inside one Android studio—so you do not bounce footage between five apps.',
  },
  {
    q: 'How much does Trimqa cost and is there a free trial?',
    a: 'Every new account starts with a 3-day free trial with full workflow access. After the trial, the subscription is ₹1,499 per month—roughly the cost of three pizzas a month (~₹50/day)—managed cleanly via billing.',
  },
  {
    q: 'How many projects and social media accounts can I connect?',
    a: 'One Trimqa account supports up to 2 isolated Projects (for example, a personal brand and a startup or client brand). Inside each project, you can connect your dedicated YouTube, Instagram, Facebook, and LinkedIn channels without any data, media, or analytics mixing between projects.',
  },
  {
    q: 'How does the AI 2D Motion Studio handle credits across 9 AI CLIs?',
    a: 'Instead of locking you into one expensive markup, Trimqa lets each project connect its own supported AI CLI agents (Antigravity, Claude Code, Devin, Codex CLI, Kilo Code, GitHub Copilot, Gemini CLI, OpenCode, and Mistral Vibe). If one engine hits its credit/quota limit mid-render, Trimqa checkpoints progress and fails over to your next connected healthy engine inside the same project.',
  },
  {
    q: 'How does Trimqa protect my YouTube, Instagram, Facebook, and LinkedIn tokens?',
    a: 'All connections use official OAuth 2.0 APIs, tokens are encrypted at rest with AES-256-GCM, 2D renders run inside isolated ephemeral sandboxes, and you can disconnect any channel or delete a project cleanly at any time.',
  },
] as const;

export const BLOG_POSTS: BlogPostEntry[] = [
  {
    slug: 'how-to-create-2d-animated-reels-on-android',
    title: 'How to Turn a Script or Raw Clip into a 2D Animated Video on Android',
    description:
      'Step-by-step workflow for converting a raw phone clip, written script, or voice recording into a finished 2D animated Reel or YouTube Short with Trimqa.',
    quickAnswer:
      'Choose Video, Script, or Voice mode inside AI 2D Studio, attach clips up to 1 GB (12 files) or paste your script, pick an editing style and caption look, and start rendering in the background while your phone stays free.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'AI 2D Studio',
    readTime: '4 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    sections: [
      {
        heading: 'Why creators stall before hitting record or post',
        paragraphs: [
          'Most creators have finished talking-head footage sitting in their camera roll or half-written scripts in notes. What slows down publishing is not ideas—it is turning flat clips into high-retention visual stories with callout cards, clean voice audio, and timed captions.',
          'Desktop motion tools require exporting large files off your phone, building compositions manually, and rendering at your desk. Trimqa moves that workflow into one background cloud pipeline triggered directly from Android.',
        ],
      },
      {
        heading: 'Three input modes built for real creator habits',
        paragraphs: [
          'Instead of forcing a blank text prompt every time, AI 2D Studio starts from whichever asset you already have ready:',
        ],
        bullets: [
          'Video Mode: Upload up to 12 clips (up to 1 GB total; oversized 4K files auto-compress safely on-device) to overlay 2D callouts, framing, and captions while keeping your real spoken voice clear.',
          'Script Mode: Paste a spoken script and pick Auto pacing (matched to your script length) or a flexible guide up to 5 minutes.',
          'Voice Mode: Drop an MP3, WAV, or M4A recording and let the pipeline build kinetic 2D visuals synced to your exact narration.',
        ],
      },
      {
        heading: 'Background rendering with automatic engine failover',
        paragraphs: [
          'Once submitted, media uploads run in the background with resumable multipart chunks directly to cloud storage. Each project supports connecting multiple AI CLI engines; if your primary provider hits quota mid-render, saved progress transfers to your next connected engine inside the same project.',
        ],
      },
    ],
  },
  {
    slug: 'creator-two-project-social-workspace-architecture',
    title: 'Why Managing Two Brands Needs Isolated Social Workspaces, Not Mixed Folders',
    description:
      'How strict per-project isolation keeps YouTube, Instagram, Facebook, LinkedIn, AI credits, and drafts separated across 2 projects on one Trimqa account.',
    quickAnswer:
      'Sharing one global feed across personal and startup channels causes accidental cross-posts and leaked analytics. Trimqa isolates each of your 2 projects at the database, channel-OAuth, AI style, and queue level.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Workspace Architecture',
    readTime: '3 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    sections: [
      {
        heading: 'The risk of mixed creator dashboards',
        paragraphs: [
          'Solo founders and creators rarely operate a single channel. Usually there is a personal founder account alongside a product or brand channel. When scheduling tools dump drafts, OAuth tokens, and analytics into one shared list, posting the wrong reel to the wrong Instagram page is only one mis-tap away.',
        ],
      },
      {
        heading: 'How Trimqa isolates up to 2 projects inside one login',
        paragraphs: [
          'Every Trimqa subscription supports up to 2 independent projects under one login while enforcing strict boundaries across all screens:',
        ],
        bullets: [
          'Channel OAuth isolation: YouTube, Instagram, Facebook, and LinkedIn tokens connected in Project 1 never appear in Project 2.',
          'AI engine & style isolation: Connected CLI credentials, custom editing styles, and personal learned notes remain project-scoped.',
          'Separate parallel render queues: Both projects can build one active video simultaneously without mixing drafts, shared links, or notifications.',
        ],
      },
    ],
  },
  {
    slug: 'all-in-one-mobile-video-workflow-vs-6-apps',
    title: 'The Real Cost of Stitching Six Creator Apps Together vs One Studio',
    description:
      'A practical breakdown comparing separate subscriptions for teleprompters, captions, audio cleanup, 2D motion, and social scheduling against ₹1,499/month.',
    quickAnswer:
      'Paying separately for a teleprompter, caption tool, audio denoiser, stock/motion editor, and social scheduler easily multiplies cost and file-transfer friction. Trimqa unifies all five layers for ₹1,499/month—less than 3 pizzas—after a 3-day free trial.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Creator Economics',
    readTime: '4 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    sections: [
      {
        heading: 'Hidden friction costs more than software fees',
        paragraphs: [
          'Beyond individual monthly subscriptions, the real tax on creators is exporting 500 MB clips across five apps just to film, remove fan noise, burn dynamic captions, schedule across four platforms, and reply to comments.',
        ],
      },
      {
        heading: 'Transparent ₹1,499/month creator pricing ("3 pizzas a month")',
        paragraphs: [
          'Instead of complex per-seat or surprise per-minute credit tiers, Trimqa uses one predictable plan: start free for 3 days, then pay ₹1,499/month (~₹50/day, about the price of three pizzas) for full mobile studio access, up to 2 projects, social connections per project, and Bring-Your-Own AI CLI engines.',
        ],
      },
    ],
  },
  {
    slug: 'word-level-captions-audio-cleaning-workflow',
    title: 'How Word-Level Captions and Voice Stabilization Improve Short-Form Retention',
    description:
      'Using neural voice cleanup, loudness normalization (-14 LUFS), and 52 Whisper-aligned caption templates to keep viewers watching without sound.',
    quickAnswer:
      'Clean voice clarity and tightly synced word-level captions eliminate early drop-off in Reels, Shorts, and LinkedIn video. Trimqa automates background noise reduction, volume leveling, and Whisper caption timing inside every render.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Audio & Captions',
    readTime: '3 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    sections: [
      {
        heading: 'Audio quality decides the first 3 seconds',
        paragraphs: [
          'Room echo, traffic hum, or overly quiet mic levels cause viewers to swipe before the first point lands. Trimqa includes toggleable neural voice denoising and automatic volume stabilization (-14 LUFS mastering) before final export.',
        ],
      },
      {
        heading: '52 flat, readable caption styles powered by word timestamps',
        paragraphs: [
          'Word-level alignment ensures animated highlights hit the exact syllable spoken—not half a second late. Creators can pick from 52 pre-tuned caption styles tailored for vertical 9:16, widescreen 16:9, and square 1:1 exports.',
        ],
      },
    ],
  },
  {
    slug: 'ai-content-calendar-for-solo-creators',
    title: 'Building a 30-Day Multi-Platform Content Calendar Without Agency Overhead',
    description:
      'How to generate structured monthly Reels, Shorts, Carousels, and text hooks scoped directly to your brand voice and connected channels.',
    quickAnswer:
      'Server-side calendar generation builds your full multi-week mix of scripts, Reels, and carousels using your project brand voice, then connects each calendar slot directly to the Teleprompter or AI 2D Studio.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Content Strategy',
    readTime: '4 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    sections: [
      {
        heading: 'From empty spreadsheet to actionable daily pieces',
        paragraphs: [
          'Staring at a blank calendar stalls consistency faster than filming. Trimqa runs server-side calendar synthesis so generation completes reliably even if your phone locks, producing hooks, scripts, and carousel angles tuned to your saved brand positioning.',
        ],
      },
      {
        heading: 'Direct handoff into Teleprompter or AI 2D Studio',
        paragraphs: [
          'Every calendar slot opens straight into either Shoot with Teleprompter (to record yourself reading the hook cleanly) or Create with 2D Studio (pre-filled with the piece script and timing guidance).',
        ],
      },
    ],
  },
];
