export const SITE = {
  brand: 'Trimqa',
  tagline: 'Mobile AI 2D Video Studio, Teleprompter & Social App',
  legalEntity: 'Simplicion Private Limited',
  email: 'simplicion.com@gmail.com',
  appId: 'com.workspace180.social_studio_mobile',
  playStoreUrl: 'https://play.google.com/store/apps/details?id=com.workspace180.social_studio_mobile',
  privacyReferenceUrl: 'https://simplicion.com/trimqa/privacy',
  termsReferenceUrl: 'https://simplicion.com/trimqa/terms',
  productHuntUrl: 'https://www.producthunt.com/products/trimqa-ai-social-studio?launch=trimqa-ai-social-studio',
  productHuntEmbedUrl: 'https://www.producthunt.com/products/trimqa-ai-social-studio?embed=true&utm_source=badge-featured&utm_medium=badge&utm_campaign=badge-trimqa-ai-social-studio',
  productHuntBadgeSrc: 'https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1385112&theme=light&t=1798370356192',
  pricing: {
    inrMonthly: 499,
    starterInr: 499,
    creatorInr: 999,
    proInr: 1499,
    currency: 'INR',
    displayPrice: 'From ₹499',
    dailyEquivalent: '₹499 / ₹999 / ₹1,499',
    trialDays: 2,
    maxProjects: 2,
    extraProjectInrMonthly: 650,
    extraProjectDisplayPrice: '₹650',
    pizzaAnalogy: 'Plans starting at ₹499/month',
    plans: [
      {
        id: 'starter_500',
        name: 'Starter',
        priceDisplay: '₹499',
        projects: '1 Project',
        videos: '35 AI Videos / mo (≤ 1m 30s)',
        revisions: '1 revision / video',
        platforms: 'Any 1 connected platform',
        summary: '2D Videos, Shorts Captions, 1 Calendar, Comment Funnel, Check & Trends',
      },
      {
        id: 'creator_1000',
        name: 'Creator',
        priceDisplay: '₹999',
        projects: '1 Project',
        videos: '45 AI Videos / mo (≤ 3m 00s)',
        revisions: '3 revisions / video',
        platforms: 'All platforms unlimited',
        summary: '2D + 3D Videos, Shared Content, Direct Auto-Post & Autopilot',
      },
      {
        id: 'pro_1500',
        name: 'Pro',
        priceDisplay: '₹1,499',
        projects: '2 Projects Included',
        videos: '80 AI Videos / mo (45 + 35, ≤ 3m 00s)',
        revisions: '3 revisions / video',
        platforms: 'All platforms across 2 isolated brands',
        summary: 'Everything in Creator across 2 projects + ₹650/mo extra slot (+35 videos)',
      },
    ],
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
  relatedFeatureAnchor: string;
  relatedFeatureLabel: string;
  sections: Array<{
    heading: string;
    paragraphs: string[];
    bullets?: string[];
  }>;
}

export const CORE_VALUE_PILLARS = [
  {
    id: 'ai-2d-studio',
    href: '/features#ai-2d-studio',
    badge: 'AI 2D Motion Studio',
    title: 'Turn scripts, clips, or voice into 2D animations',
    description:
      'Upload up to 12 video clips (1 GB batch), paste a script, or drop voiceover audio. Connect up to 9 AI CLI engines with automatic credit failover plus 1080p/2K upscaling and noise cleanup.',
  },
  {
    id: 'shoot-and-edit',
    href: '/features#teleprompter-editor',
    badge: 'Teleprompter + Editor',
    title: 'Film with a teleprompter and cut on one timeline',
    description:
      'Record directly on your phone with a scrolling script, trim and speed-ramp clips, apply 52 word-level Whisper caption presets, and normalize speech to -14 LUFS.',
  },
  {
    id: 'projects-and-publish',
    href: '/features#project-isolation',
    badge: 'From ₹499/mo · Pro 2 Projects',
    title: 'Keep creator brands isolated — scale anytime',
    description:
      'Start on Starter (₹499/mo, 1 project, 35 videos), upgrade to Creator (₹999/mo, 45 videos & all automation), or choose Pro (₹1,499/mo, 2 isolated projects & 80 videos) and add extra projects at ₹650/mo (+35 videos each).',
  },
] as const;

export const WORKFLOW_STEPS = [
  {
    step: '01',
    title: 'Shoot on teleprompter or drop existing clips',
    detail: 'Read your script straight into the Android camera, paste spoken copy, or select up to 12 clips (1 GB total) right from your gallery.',
  },
  {
    step: '02',
    title: 'Render 2D motion, clean voice, and captions in background',
    detail: 'Upload runs cleanly in multipart chunks while AI 2D Studio upscales video, filters fan noise, stabilizes volume, and aligns word-level captions.',
  },
  {
    step: '03',
    title: 'Publish across isolated brands without cross-posting',
    detail: 'Review or schedule directly to each project’s YouTube, Instagram, Facebook Pages, and LinkedIn (1 project on Starter/Creator, 2 included on Pro, extra projects ₹650/mo) with comment/DM automation ready.',
  },
] as const;

export const FEATURE_GROUPS = [
  {
    id: 'ai-2d-studio',
    tag: 'Creation Engine',
    title: 'AI 2D Motion Studio',
    points: [
      'Three focused modes: Video (up to 12 clips / 1 GB total), Script (Auto pacing or flexible 15s to 300s), and Voice (MP3/WAV/M4A up to 10 MB).',
      'Toggleable 1080p/2K upscaling, DeepFilterNet3 background noise cleanup, and -14 LUFS loudness stabilization.',
      'Connect up to 9 AI CLI engines per project (Antigravity, Claude Code, Devin, Codex CLI, Kilo Code, GitHub Copilot, Gemini CLI, OpenCode, Mistral Vibe) with checkpoint failover.',
    ],
  },
  {
    id: 'teleprompter-editor',
    tag: 'Filming & Editing',
    title: 'Teleprompter Camera & Multi-Track Editor',
    points: [
      'Adjustable mobile teleprompter camera so you record talking-head videos smoothly in one take.',
      '52 flat, legible caption styles synced at word level with Whisper across 9:16 Reels/Shorts, 16:9 YouTube, and 1:1 posts.',
      'Built-in voice leveling and direct publishing to your project library or connected social feeds.',
    ],
  },
  {
    id: 'content-calendar',
    tag: 'Planning & Auto-Post',
    title: 'Server-Side Content Calendar & Publishing',
    points: [
      'Monthly content calendars generate on the server so background synthesis completes reliably even if your phone screen locks.',
      'Launch any calendar slot straight into Shoot with Teleprompter or Create with AI 2D Studio pre-filled with the piece script.',
      'Official OAuth 2.0 integrations for YouTube, Instagram, Facebook Pages, and LinkedIn.',
    ],
  },
  {
    id: 'project-isolation',
    tag: 'Workspace Isolation',
    title: 'Isolated Projects & Engagement Inbox',
    points: [
      'Includes 1 isolated project on Starter/Creator, 2 projects on Pro (₹1,499/mo), plus extra projects at ₹650/mo (+35 AI videos/slot).',
      'Project-scoped comment replies, DM automation rules, lead tracking, and analytics with zero cross-project mixing.',
      'AES-256-GCM encryption for OAuth and CLI tokens plus password-confirmed full project deletion.',
    ],
  },
] as const;

export const REPLACED_TOOLS = [
  {
    job: 'Teleprompter recording app',
    separateCost: 'Separate app login + camera roll exports',
    trimqa: 'Built-in Android teleprompter shoot camera',
  },
  {
    job: '2D animation & motion graphics',
    separateCost: 'Desktop timeline + per-clip freelancer wait',
    trimqa: 'AI 2D Motion Studio (Video / Script / Voice)',
  },
  {
    job: 'Word-level caption generator',
    separateCost: 'Separate subtitle app + monthly export caps',
    trimqa: '52 caption styles + Whisper word timing',
  },
  {
    job: 'Background noise & audio leveling',
    separateCost: 'Re-uploading 500 MB footage to audio tools',
    trimqa: 'DeepFilterNet3 noise clean & -14 LUFS stabilize',
  },
  {
    job: 'Multi-channel scheduler & inbox',
    separateCost: 'Per-brand seat fees + risk of posting to wrong page',
    trimqa: '2 isolated projects included (+₹650/mo per extra)',
  },
] as const;

export const HOME_FAQS = [
  {
    q: 'What does Trimqa replace for an Android creator?',
    a: 'Trimqa unifies mobile teleprompter shooting, word-level captioning, audio cleanup, AI 2D animated video creation, content calendar scheduling, and comment/DM automation in one Android app so you do not transfer large clips between disconnected tools.',
  },
  {
    q: 'How much does Trimqa cost and how does the 48-hour AutoPay trial work?',
    a: 'Every newly created account starts with a 48-hour ₹1 AutoPay trial (up to 2 AI videos). After the trial, continue automatically on Starter (₹499/mo: 1 project, 35 videos), Creator (₹999/mo: 1 project, 45 videos, 3D & all automation unlocked), or Pro (₹1,499/mo: 2 projects, 80 videos, all features).',
  },
  {
    q: 'How many projects and social media accounts can I connect?',
    a: 'Starter (₹499/mo) supports 1 project and any 1 platform. Creator (₹999/mo) supports 1 project and all platforms, while Pro (₹1,499/mo) includes 2 completely isolated Projects and all platforms. Creator and Pro can add extra projects at ₹650/mo (+35 videos/slot).',
  },
  {
    q: 'How do 9 AI CLI engines and automatic failover work?',
    a: 'Each project can connect supported AI CLI accounts including Antigravity, Claude Code, Devin, Codex CLI, Kilo Code, GitHub Copilot, Gemini CLI, OpenCode, and Mistral Vibe. When one provider hits quota mid-render, Trimqa saves a checkpoint archive and switches automatically to the next healthy engine inside that project.',
  },
  {
    q: 'How are YouTube, Instagram, Facebook, and LinkedIn credentials secured?',
    a: 'Channel connections use official OAuth 2.0 APIs encrypted at rest with AES-256-GCM. AI 2D renders execute inside isolated ephemeral containers, and deleting a project with password confirmation removes its connected links, media objects, and project history.',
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
    relatedFeatureAnchor: '/features#ai-2d-studio',
    relatedFeatureLabel: 'Explore AI 2D Motion Studio',
    sections: [
      {
        heading: 'Why creators stall before hitting record or post',
        paragraphs: [
          'Most creators already have talking-head clips in their gallery or rough scripts in their notes. What delays publishing is turning flat footage into engaging reels with clean voice audio, timed captions, and visual callouts.',
          'Desktop motion editors force you to copy large files off your phone and animate keyframes manually. Trimqa moves that pipeline into background cloud rendering triggered straight from Android.',
        ],
      },
      {
        heading: 'Three input modes built for real creator habits',
        paragraphs: [
          'Instead of forcing a blank text box every time, AI 2D Studio adapts to whichever asset you have ready:',
        ],
        bullets: [
          'Video Mode: Upload up to 12 clips (up to 1 GB total; oversized 4K files auto-compress on-device) to overlay 2D callouts, framing, and captions while keeping your real spoken voice.',
          'Script Mode: Paste your script and select Auto pacing (matched to script length) or a flexible guide up to 5 minutes.',
          'Voice Mode: Upload an MP3, WAV, or M4A recording and generate synced 2D visuals around your narration.',
        ],
      },
      {
        heading: 'Background rendering with automatic engine failover',
        paragraphs: [
          'Uploads run with resumable multipart chunks directly to cloud storage. Each project supports connecting multiple AI CLI engines; if your primary provider reaches its credit cap mid-render, saved progress continues on your next connected engine in that project.',
        ],
      },
    ],
  },
  {
    slug: 'creator-two-project-social-workspace-architecture',
    title: 'Why Managing Two Brands Needs Isolated Social Workspaces, Not Mixed Folders',
    description:
      'How strict per-project isolation keeps YouTube, Instagram, Facebook, LinkedIn, AI credits, and drafts separated across isolated projects on Pro.',
    quickAnswer:
      'Sharing one global feed across personal and startup channels invites accidental cross-posts and mixed analytics. Trimqa Pro isolates both of your projects across OAuth tokens, AI accounts, media libraries, and render queues.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Workspace Architecture',
    readTime: '3 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    relatedFeatureAnchor: '/features#project-isolation',
    relatedFeatureLabel: 'See 2-Project Isolation Architecture',
    sections: [
      {
        heading: 'The risk of mixed creator dashboards',
        paragraphs: [
          'Solo founders and creators often run both a personal account and a company or product channel. When tools store all drafts, tokens, and analytics inside one shared list, one mis-tap can publish a reel to the wrong page.',
        ],
      },
      {
        heading: 'How Trimqa isolates up to 2 projects inside one login',
        paragraphs: [
          'Every Trimqa subscription includes up to 2 independent project workspaces under one login with clear boundaries across every screen:',
        ],
        bullets: [
          'Channel OAuth isolation: YouTube, Instagram, Facebook, and LinkedIn accounts linked to Project 1 never appear in Project 2.',
          'AI engine & style isolation: Connected CLI credentials, saved styles, and brand voice rules stay scoped to each project.',
          'Parallel project queues: Both projects can run their own active 2D render simultaneously without mixing drafts or notifications.',
        ],
      },
    ],
  },
  {
    slug: 'all-in-one-mobile-video-workflow-vs-6-apps',
    title: 'The Real Cost of Stitching Six Creator Apps Together vs One Studio',
    description:
      'A practical breakdown comparing separate workflows for teleprompters, captions, audio cleanup, 2D motion, and social scheduling against plans starting at ₹499/month.',
    quickAnswer:
      'Paying separately for a teleprompter, subtitle editor, audio denoiser, 2D motion tool, and social scheduler multiplies cost and file-transfer friction. Trimqa unifies them in one Android studio starting at ₹499/month (Starter), ₹999/month (Creator), and ₹1,499/month (Pro).',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Creator Economics',
    readTime: '4 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    relatedFeatureAnchor: '/#pricing',
    relatedFeatureLabel: 'Compare Trimqa Plans (₹499–₹1,499/mo)',
    sections: [
      {
        heading: 'File-transfer friction slows down consistency',
        paragraphs: [
          'Beyond overlapping monthly charges, exporting 500 MB clips across multiple apps just to read a script, filter background hum, burn captions, schedule posts, and answer comments eats hours every week.',
        ],
      },
      {
        heading: 'Predictable 3-tier creator pricing (₹499 / ₹999 / ₹1,499)',
        paragraphs: [
          'Trimqa uses transparent creator pricing: start with a 48-hour ₹1 AutoPay trial (2 AI videos), then choose Starter (₹499/month: 35 2D/Shorts caption videos up to 90s, 1 project, 1 platform), Creator (₹999/month: 45 2D/3D videos up to 3 min, all automation unlocked), or Pro (₹1,499/month: 2 isolated projects & 80 AI videos) — plus ₹650/month for each additional project (+35 videos).',
        ],
      },
    ],
  },
  {
    slug: 'word-level-captions-audio-cleaning-workflow',
    title: 'How Word-Level Captions and Voice Stabilization Improve Short-Form Retention',
    description:
      'Using neural voice cleanup, loudness normalization (-14 LUFS), and 52 Whisper-aligned caption presets to hold attention on Reels, Shorts, and LinkedIn video.',
    quickAnswer:
      'Clean speech and tightly synced word-level captions stop viewers from swiping past muffled mobile audio. Trimqa automates background noise cleanup, -14 LUFS loudness stabilization, and Whisper word alignment.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Audio & Captions',
    readTime: '3 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    relatedFeatureAnchor: '/features#teleprompter-editor',
    relatedFeatureLabel: 'Explore Teleprompter & Captions',
    sections: [
      {
        heading: 'Audio clarity decides the opening seconds',
        paragraphs: [
          'Ceiling fan noise, street traffic, or quiet microphone gain makes viewers leave before your main point starts. Trimqa provides toggleable DeepFilterNet3 noise cleanup and -14 LUFS loudness stabilization before final export.',
        ],
      },
      {
        heading: '52 flat, legible caption presets synced to every word',
        paragraphs: [
          'Word-level timing highlights each word right when spoken rather than lagging behind in chunky blocks. Pick from 52 caption presets built for vertical 9:16 Reels/Shorts, 16:9 YouTube, and 1:1 posts.',
        ],
      },
    ],
  },
  {
    slug: 'ai-content-calendar-for-solo-creators',
    title: 'Building a 30-Day Multi-Platform Content Calendar Without Agency Overhead',
    description:
      'How server-side content calendars turn your brand voice into structured monthly Reels, Shorts, and Carousels ready for Teleprompter shooting or AI 2D rendering.',
    quickAnswer:
      'Server-side calendar synthesis creates a full monthly plan of Reels, Carousels, and hooks aligned to your saved brand positioning, then opens each slot straight into Teleprompter Shoot or AI 2D Studio.',
    publishedAt: '2026-12-27',
    updatedAt: '2026-12-27',
    category: 'Content Strategy',
    readTime: '4 min read',
    author: 'Trimqa Editorial',
    authorRole: 'Simplicion Product Engineering',
    relatedFeatureAnchor: '/features#content-calendar',
    relatedFeatureLabel: 'Explore Server-Side Calendar',
    sections: [
      {
        heading: 'Consistent execution beats blank spreadsheets',
        paragraphs: [
          'Staring at an empty planner stalls weekly posting faster than editing. Trimqa builds your calendar on the server so generation finishes reliably even when your phone locks, producing daily briefs aligned to your saved project voice.',
        ],
      },
      {
        heading: 'One-tap handoff into filming or 2D creation',
        paragraphs: [
          'Tap any scheduled piece to launch Shoot with Teleprompter for talking-head recording, or Create with 2D Studio with your script and editing instructions already loaded.',
        ],
      },
    ],
  },
];

export function formatDisplayDate(isoDate: string): string {
  const parsed = new Date(`${isoDate}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime())) return isoDate;
  return new Intl.DateTimeFormat('en-US', {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
    timeZone: 'UTC',
  }).format(parsed);
}
