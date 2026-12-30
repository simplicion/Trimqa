# Trimqa / 180 Social Studio — Architecture & Tech Stack Audit Report

**Audit Scope:** Full-stack monorepo inspection across `apps/`, `packages/`, `services/`, `.github/workflows/pipeline.yml`, and live AWS production hosts (`i-02dd1a67cdde18ff0` API/Redis, `i-09ff750d6ebfbd694` Render Worker #1, `i-0b33b333af3ab923b` Render Worker #2, AWS RDS `social-studio-db` + RDS Proxy `social-studio-db-proxy`, AWS ECR `trimqa-render-sandbox`). Every version, package, and limit below is verified directly against workspace manifests and live cluster probes.

---

## 1. High-Level System Architecture

Trimqa uses a **decoupled modular-monorepo architecture**: a thin-client Flutter mobile app talks over HTTPS/Nginx to a clustered Node.js/TypeScript API server, which offloads heavy media transcoding, URL extraction, AI inference, web scraping, and container-isolated 2D/3D video rendering over VPC Redis + RDS Proxy to a multi-node fleet of worker EC2s backed by PostgreSQL, Redis, AWS ECR, and Cloudflare R2.

```mermaid
flowchart TB
    subgraph Clients["Client Layer"]
        Mobile["Flutter Mobile App (apps/frontend, Dart ^3.13.2)\nRiverpod · Dio · GoRouter · Local Camera/Video Editor"]
        Marketing["Public Marketing & Smart Links (apps/marketing)\nAstro ^5.7.0 on Cloudflare Workers"]
    end

    subgraph Edge["API + Redis Node (AWS EC2 t3.medium · 2 vCPU · 3.7 GiB RAM + 2 GiB Swap · media-worker offloaded)"]
        Nginx["Nginx Reverse Proxy\nworker_connections 4096"]
        PM2API["PM2 Cluster: 180socialstudio-backend (instances: max = 2)\nExpress 4.21 · TypeScript 5.7 (tsx) · --max-old-space-size=768\nURL_IMPORT_OFFLOAD_TO_WORKER=true · ENABLE_MEDIA_WORKER=false"]
        PythonSidecars["Python Sidecars (FastAPI + Uvicorn)\ntrend-worker :4010 (active) · diarize :4020 · align :4030 (optional)"]
        Redis[("VPC-Shared Redis 7.0.15 (172.31.13.31:6379)\nmaxmemory 512 MB · ACL Auth · SG 172.31.0.0/16\nCache · Rate Limits · Locks · BLPOP Queues · Lua AI/Import Metering")]
        Nginx --> PM2API
        PM2API <--> Redis
        PM2API --> PythonSidecars
    end

    subgraph Data["Managed Storage & Persistence"]
        RDSProxy["AWS RDS Proxy\nsocial-studio-db-proxy (?pgbouncer=true)"]
        RDS[("AWS RDS PostgreSQL 16.16\nsocial-studio-db · db.t4g.medium (4 GiB RAM) · 20 GB gp3\n45 Prisma Models")]
        R2[("Cloudflare R2 (S3 API)\nHLS Chunks · Renders · Raw GC")]
        ECR[("AWS ECR\ntrimqa-render-sandbox:latest")]
        RDSProxy <--> RDS
    end

    subgraph RenderFleet["2× Render & Media Worker Nodes (c6i.xlarge each = 8 vCPU · 15.2 GiB RAM Total)"]
        RW["PM2 Fork: 180socialstudio-render-worker\nFair SKIP LOCKED Poller · host-container-semaphore (max 2/node)\nCarousel & Character Workers"]
        MW["PM2 Fork: 180socialstudio-media-worker\nMEDIA_WORKER_CONCURRENCY=2/node · HLS fMP4 + URL Import"]
        Sandbox["Docker 29.10.2 Hardened Ephemeral Sandboxes (pulled from AWS ECR)\nMAX_CONCURRENCY=2/node · 4/cluster · 4 vCPU · 3500m RAM · --read-only · --cap-drop=ALL\n15 AI CLIs · Remotion 4 · Three.js · FFmpeg · Blender 4.2 · Manim · Piper/Gemini TTS"]
        RW --> Sandbox
    end

    Mobile -->|HTTPS / REST| Nginx
    Mobile -->|Direct Presigned PUT + HLS Playback| R2
    Marketing -->|Deep Links /S/code + Pages| Mobile
    PM2API <-->|Prisma Pool limit=10/worker| RDSProxy
    MW <-->|BLPOP process_queue + url_import_queue| Redis
    MW <-->|Prisma + Raw/HLS R2 Transfer| RDSProxy
    MW <--> R2
    RW <-->|Prisma Pool via Proxy| RDSProxy
    RW <-->|Assets & Final MP4 / Thumbnails| R2
    ECR -.->|Fast Pull| Sandbox
```

### Architectural Pattern
1. **Modular Monolith API + Polyglot Domain Packages (`apps/backend` + `packages/domains/*`):** Business logic is separated by domain (`ai`, `social-media`, `rag`, `automations`) and database boundaries (`@workspace/db` and `@workspace/db-social-studio`) rather than split into 10 networked microservices, avoiding network hops while keeping modules cleanly isolated.
2. **Event/Queue-Driven Heavy Compute Separation:** HTTP handlers never run FFmpeg transcoding, `yt-dlp` extraction, or AI video compilation inline. Both Library media compression (`trimqa:library:process_queue`) and URL imports (`trimqa:library:url-import:queue:v1`) offload over VPC Redis `BLPOP` to the worker nodes (`URL_IMPORT_OFFLOAD_TO_WORKER=true`, `ENABLE_MEDIA_WORKER=false` on API EC2). 2D AI renders enqueue durable PostgreSQL `VideoRenderJob` rows claimed via fair round-robin `FOR UPDATE SKIP LOCKED`, bounded per host by `host-container-semaphore` across renders, carousels, and character builds.
3. **Host-Enforced Untrusted-Code Sandboxing:** AI CLI agents write real React/TypeScript/Remotion/Python code inside isolated Docker containers (`--read-only`, `--cap-drop=ALL`, `--security-opt no-new-privileges`, memory/CPU/PID cgroups, no database/R2 credentials inside the container). API keys and OAuth tokens stay encrypted on the host (`aes-256-gcm` vault) and local UNIX socket proxies (`/workspace/.tts.sock`) keep secrets off container filesystems.
4. **Offline-First Edge Media Flow:** Mobile uploads bypass the Node.js event loop via presigned R2 URLs, start optimistic local studio jobs immediately while R2 uploads/HLS transcoding finish in parallel, and clean up uncompressed `library-raw/` objects on completion or via 1-hour garbage collection.

---

## 2. Why TypeScript Is Used (and Where Other Languages Fit)

Trimqa is built on a **TypeScript-first core (`typescript@^5.7.3`)** orchestrated by `pnpm@9.0.0` workspaces and `turbo` (`turbo.json`), paired deliberately with **Dart (Flutter)** for mobile UI and **Python** for ML/scientific media processing.

| Language | Where Used | Why It Is Used There | Why Not One Single Language Everywhere? |
| :--- | :--- | :--- | :--- |
| **TypeScript** (`Node >= 20`) | `apps/backend`, `services/render-worker`, `packages/*`, Remotion templates, `apps/marketing` | End-to-end type safety across Express routes, `zod` contracts, Prisma ORM (`45` models), Redis Lua scripting, and **native alignment with React/Remotion `4.x` + Three.js** inside the video sandbox. | Not suited for native 60fps Android UI hardware integration (Flutter) or native PyTorch/CUDA ML pipelines (Python). |
| **Dart (`^3.13.2`)** | `apps/frontend` (Flutter `1.0.54+55`) | Native AOT-compiled mobile UI (`Impeller`/Skia), direct hardware `camera`, `video_player`, and native `pro_video_editor` / `pro_image_editor` integration across Android/iOS from one codebase. | Cannot share TypeScript server packages directly; bridged via strict REST + `zod` JSON contracts. |
| **Python (`3.10–3.12`)** | `services/trend-worker`, `diarize-worker`, `align-worker`, sandbox `Manim`/`MoviePy`/`DeepFilterNet3`/`faster-whisper`/`rembg` | Best-in-class ecosystem for speaker diarization (`pyannote.audio`), forced word alignment (`wav2vec2`), mathematical animation (`manim`), noise suppression (`DeepFilterNet3`), and resilient web scraping (`scrapling`). | Higher RAM footprint per worker (`500M–1100M` PM2 caps) and weaker monorepo tooling for HTTP APIs/Remotion than Node+TS. |
| **Bash** | `sandbox/run-job.sh`, `tts-generate.sh`, `bootstrap-worker.sh` | Glue layer inside hardened Alpine/Debian/Ubuntu containers for pre-flight checks, FFmpeg pipelines, frame-0 non-blank validation gates, and CLI invocation. | Kept strictly to orchestration scripts; complex logic stays in TS/Node/Python. |

### Why TypeScript Was Better Than Python/Go/Java Specifically for Trimqa
1. **Remotion + Three.js Native Stack:** The 2D/3D Studio asks AI agents to generate React + Three.js + Remotion TypeScript compositions. Keeping both the backend/orchestrator (`services/render-worker`) and the video template engine (`template-remotion`) in TypeScript enables shared Zod visual specs (`@workspace/video-contracts`), shared AST/lint validation, and unified tooling.
2. **Low RAM Overhead on Small Cloud Instances:** An Express TypeScript cluster worker runs cleanly under `--max-old-space-size=768` (`~200–350 MB` steady RSS), leaving room on a `3.7 GiB` `t3.medium` for Redis + Media Worker + Trend Worker. A Spring Boot / Kafka JVM stack would consume `2+ GiB` idle before handling a single user request.
3. **Rapid Domain Sharing Without Network Overhead:** `packages/domains/ai`, `packages/domains/social-media`, `packages/video-contracts`, and `packages/video-engine-runtime` share exact TypeScript interfaces with zero protobuf/gRPC serialization boilerplate (`pnpm` workspace symlinks + `tsx` runtime).

---

## 3. Complete Tech Stack & Tooling Reference

### 3.1 Mobile App & Web Marketing Frontend

| Layer | Tool / Library (Verified Version) | Purpose in Trimqa | Why Good Right Now | Stronger Alternative & When to Upgrade |
| :--- | :--- | :--- | :--- | :--- |
| **Mobile Framework** | Flutter SDK / Dart `^3.13.2` (`1.0.54+55`) | Cross-platform Android/iOS creator app (`apps/frontend`) | Native performance, crisp dark-mode UI, single codebase, fast release APK/AAB builds (`77.38 MB` APK / `146.49 MB` AAB). | Native Kotlin + SwiftUI only if platform-specific ARKit/Metal timelines become mandatory (`>5` mobile engineers). |
| **State Management** | `flutter_riverpod` (`^2.5.1`) | Reactive project-scoped state (`ProjectState`, `Studio`, `Library`, `Billing`) | Compile-safe providers, clean async invalidation on project switch, zero BuildContext coupling. | Adequate at any scale; consider `riverpod_generator` codegen if provider count doubles. |
| **Routing & Deep Links** | `go_router` (`^17.5.0`) + `app_links` (`^7.2.1`) | Declarative routes, 4-tab shell, `/S/<code>` Android App Links & invite attribution | Handles authenticated redirects, cold-start deep links, and subscription lock guards cleanly. | Keep; no replacement needed. |
| **HTTP & Secure Auth** | `dio` (`^5.5.0+1`) + `flutter_secure_storage` (`^11.2.0`) + `shared_preferences` (`^2.3.2`) | JWT Bearer + refresh interceptors, upload progress streams, encrypted token storage, lightweight UI prefs | Interceptors automate token refresh/retry; `X-Project-Id` injection stays centralized. | Add HTTP/3 cronet adapter (`cronet_http`) later for faster rural mobile uploads. |
| **On-Device Media** | `camera` (`^0.12.1`), `video_player` (`^2.14.0`), `audioplayers` (`^6.8.1`), `pro_video_editor` (local plugin), `pro_image_editor` (`^13.5.0`) | Teleprompter recording, native HLS/MP4 playback, frame-accurate local trimming/image editing | Hardware-accelerated codecs avoid burning server CPU for simple trims and overlays. | Upgrade `video_player` wrapper to `media_kit` (`libmpv`) if exotic codecs fail on older Android devices. |
| **UI Effects & Charts** | `fl_chart` (`^1.3.2`), `flutter_svg` (`^2.6.0`), `flutter_animate` (`^4.5.2`), `flutter_markdown` (`^0.7.7+1`), `flex_color_picker` (`^3.8.0`) | Engagement analytics graphs, native brand SVGs, bottom-sheet/FAB spring physics, markdown chat | Lightweight, minimal binary overhead, expressive custom creator UI. | Custom FragmentShaders (`ui.FragmentProgram`) if advanced GPU visualizers are added. |
| **Push, Web & Auth** | `firebase_core` (`^4.15.0`), `firebase_messaging` (`^16.7.0`), `google_sign_in` (`^7.2.0`), `webview_flutter` (`^4.14.1`), `share_plus` (`^13.3.0`) | FCM push notifications, Google OAuth, 180 Pay in-app checkout WebView, smart link sharing | Battle-tested Google SDKs with reliable background delivery. | Native Google Play Billing SDK (`in_app_purchase`) if distributing subscriptions via Play Store billing mandate. |
| **Marketing Web & Links** | `astro` (`^5.7.0`), `@astrojs/sitemap` (`^3.3.0`), `wrangler` (`^4.14.0`) | Static/edge marketing site + `/S/<code>` universal link fallback on Cloudflare Workers (`apps/marketing`) | Sub-50ms global edge TTFB, zero origin server load, free-tier friendly. | Keep on Cloudflare Workers indefinitely. |

### 3.2 Backend API, Monorepo Build & Orchestration

| Layer | Tool / Library (Verified Version) | Purpose in Trimqa | Why Good Right Now | Stronger Alternative & When to Upgrade |
| :--- | :--- | :--- | :--- | :--- |
| **Monorepo & Build** | `pnpm@9.0.0` + `turbo` (`turbo.json`) | Dependency deduplication, workspace linking (`workspace:*`), incremental task DAG (`build`, `lint`, `dev`) | Strict `node_modules` isolation + fast cached CI builds (`apps/*` + `packages/*` + `services/*`). | Add Turborepo remote build cache on S3/R2 when team >3 devs. |
| **Runtime & Compiler** | Node.js `>=20.0.0`, `typescript` (`^5.7.3`), `tsx` (`^4.19.3`) | Executes TypeScript services directly without brittle relative path build steps across domain packages | Fast startup, clean stack traces with source lines, zero transpile friction during iteration. | Compile production bundles with `tsup`/`esbuild` only if cold-boot memory needs further trimming. |
| **Web Framework** | `express` (`^4.21.2`), `compression` (`^1.8.1`), `cors` (`^2.8.5`), `multer` (`^1.4.5-lts.1`) | REST API routing (`/api/v1/*`), gzip (`>=2048B`), strict CORS allowlist, bounded multipart streams | Massive middleware ecosystem, predictable lifecycle, low memory footprint, `http.Server` keepalive tuning (`65s`). | **Fastify** (`2–3×` faster JSON serialization) only if API CPU becomes saturated after caching (`>3,000 req/s`). |
| **Process Manager** | PM2 (`ecosystem.config.cjs`) | Cluster mode (`instances: 'max'`) for API + memory-bounded daemons for workers (`max_memory_restart`) | Zero-downtime reloads, automatic crash restarts, built-in memory watchdog. | **ECS Fargate / Kubernetes** once scaling beyond 2–3 EC2 instances or needing auto-scaling. |
| **Validation & Parsing** | `zod` (`^3.24.2` / `^4.4.3`), `jsonrepair` (`^3.15.0`), `mammoth` (`^1.12.1`), `pdf-parse` (`^2.4.5`), `sharp` (`^0.35.5`) | Input schemas, recovering malformed LLM JSON, DOCX/PDF text extraction for scripts/library, image processing | Eliminates fragile regex parsing and prevents crashes on messy LLM outputs or user docs. | Keep; `zod` v4 improves runtime validation throughput further as packages align. |
| **Cron & Queues** | `bullmq` (`^6.9.8`), `node-cron` (`^3.0.3`), custom `VideoAgentCalendarScheduler` (`30s`) & `SocialPublishScheduler` | Persistent Redis queues (`bullmq`), scheduled post drops, calendar AI autopilot loops, media `BLPOP` worker | Durable retries/backoff + lease recovery without provisioning a JVM message broker. | **Temporal.io** or **SQS + Lambda** if multi-day stateful DAG workflows exceed 100k concurrent jobs. |

### 3.3 Databases, ORM, Caching & Rate Limiting

| Layer | Tool / Library (Verified Version) | Purpose in Trimqa | Why Good Right Now | Stronger Alternative & When to Upgrade |
| :--- | :--- | :--- | :--- | :--- |
| **Primary Database & Proxy** | PostgreSQL `16.16` (AWS RDS **`db.t4g.medium`**, `4 GiB` RAM, `20 GB gp3`) + **AWS RDS Proxy** (`social-studio-db-proxy`) | System of record for `45` Prisma models (users, projects, billing slots, calendars, posts, render jobs, library assets) with managed connection multiplexing | ACID transactions (`withAtomicUserTransaction`), `FOR UPDATE SKIP LOCKED` fair job queue, and RDS Proxy (`?pgbouncer=true`) prevents direct connection exhaustion across multi-node workers. | Multi-AZ standby + Read Replica if regional HA or read-heavy analytics queries exceed 1 primary writer. |
| **ORM & Pool Isolation** | `prisma` / `@prisma/client` (`^5.22.0` / `^6.4.1`) | Type-safe SQL queries across `@workspace/db` & `@workspace/db-social-studio`, bounded pool helper (`buildBoundedDatabaseUrl`: `10` prod / `8` dev conns, `pool_timeout=15`) | Cleanly caps per-process Postgres connections inside each PM2 worker and pairs directly with RDS Proxy. | Raw `pg` prepared queries only on extreme hot paths if Prisma serialization overhead ever becomes measurable. |
| **Cache, Locks & Offload Queues** | Redis `7.0.15` (`ioredis@^5.4.1`, VPC `172.31.13.31:6379`) + `SharedCacheAdapter` | Read-through L1+Redis JSON cache (`getOrSetCacheJson`), distributed `SET NX EX` locks, rate limiters, `BLPOP` media/URL-import offload queues, atomic Lua AI/import metering | Sub-millisecond reads (`k6-01` warm `p(95)=140.57ms`) + password-protected VPC binding (`<50 MB` RAM of `512 MB` maxmemory cap). | **AWS ElastiCache (Redis)** off the API EC2 before adding a 2nd API node behind an ALB. |

### 3.4 AI Models, Prompt Routing & Sandbox Agent CLIs

| Layer | Tool / Library (Verified Version) | Purpose in Trimqa | Why Good Right Now | Stronger Alternative & When to Upgrade |
| :--- | :--- | :--- | :--- | :--- |
| **Cloud AI SDKs** | `@anthropic-ai/sdk` (`^0.36.1`), `@google/generative-ai` (`^0.21.0`), `openai` (`^4.83.0`), OpenAI-compat Groq gateway | Cloud AI routing (`packages/domains/ai/src/kernel/model-config.ts`) for chat, trend analysis, scripts, autopilot, director | Automatic provider fallback (`gemini -> openai -> groq -> claude`), per-task token/cost policies, Lua spend limits (`$0.15` trial / `$2.00` monthly cap). | Unified gateway (**LiteLLM** / **Cloudflare AI Gateway**) if managing >10 providers or fine-grained observability dashboards. |
| **Active Cloud Models** | General: `gpt-6-luna`, `gemini-3.5-flash-lite`, `claude-sonnet-5-5`, `llama-3.3-70b-versatile`<br>Director: `gemini-3.8-flash`, `gpt-6.1-terra`, `claude-opus-5-5` | Low-cost fast text/ideation vs. high-reasoning tool-calling for 2D video planning | Retired legacy models blocked automatically via `RETIRED` regex guard; balances cost (`$0.10–$0.25/M` in) vs. quality. | Add semantic prompt cache + small fine-tuned LoRA classifier for zero-cost safety/hook scoring. |
| **Local ML Inference** | `@xenova/transformers` (`^2.17.2`) | In-process embeddings / lightweight local transformer utilities without external HTTP roundtrip | Zero per-token API fees on supported small tasks. | Move heavy embedding workloads to a dedicated vector service (**pgvector** / **Qdrant**) if RAG corpus scales >1M chunks. |
| **15 Sandbox Agent CLIs** | Claude Code, Antigravity, Devin, Codex CLI, Kiro CLI, Cline, Goose, Kilo Code, GitHub Copilot CLI, Gemini CLI, OpenCode, Qwen Code, Aider, Mistral Vibe, Rovo Dev (`acli`) | Autonomous coding/design agents writing Remotion + Three.js + Python video compositions inside Docker | Lets users bring their own free/OAuth/API CLI subscriptions (zero token markup from Trimqa) with auto quota-failover across connected accounts. | Pre-bake slim specialized container images (`sandbox-base` vs. `sandbox-3d`) to speed CI builds and reduce disk footprint. |

### 3.5 Video, Audio, 3D Graphics, TTS & STT Compiling Pipeline

| Layer | Tool / Library (Verified Version) | Purpose in Trimqa | Why Good Right Now | Stronger Alternative & When to Upgrade |
| :--- | :--- | :--- | :--- | :--- |
| **Programmatic Video** | `remotion` (`^4.0.0`), `@remotion/cli`, `@remotion/renderer`, `@remotion/media-utils`, `@remotion/transitions`, `@remotion/shapes` | Frame-accurate Chromium/Headless React composition compiler rendering scenes, captions, motion typography (`template-remotion`) | Deterministically combines React layouts, CSS/SVG vectors, and Chromium headless capture (`--shm-size=1g`). | Dedicated headless **GPU cluster** (`g5.xlarge` NVENC) when 4K/60fps 3D renders exceed CPU budget. |
| **3D, Physics & Motion** | `three` (`^0.170.0`), `@react-three/fiber` (`^8.17.10`), `@react-three/drei` (`^9.117.3`), `@react-three/rapier` (`^1.5.0`), `gsap`, `framer-motion`, `lottie-web`, `tone`, **Blender `4.2.12` LTS** | 3D scenes, physics simulations, rigged characters, procedural vector/Lottie motion, generative audio (`Tone.js`) | Gives solo creators agency-level 3D/motion visuals inside reproducible TSX scenes. | Pre-warmed Blender asset cache volume (`EFS`/`NVMe`) if heavy `.blend` renders become frequent. |
| **Video/Audio/HLS Transcoding** | `ffmpeg` + `fluent-ffmpeg` (`^2.1.3`) + `@ffmpeg-installer/ffmpeg` + `@ffprobe-installer/ffprobe`, `manim`, `moviepy` (`>=2.0`), `auto-editor` | Library fMP4 HLS dual-tier packaging (`360p` + `1080p` + `thumb.jpg`), frame-0 blank check, silence removal, mathematical explainers | Industry-standard codec reliability (`H.264/AAC`); chunked HLS cuts storage/bandwidth while keeping instant seek. | Hardware-accelerated FFmpeg (`NVENC` on GPU EC2 or **Cloudflare Stream** / **AWS MediaConvert**) once concurrent Library uploads >20/min. |
| **Raster / Vector / BG Removal** | `sharp` (`^0.35.5`), `@napi-rs/canvas` (`^0.1.80`), `librsvg`, `playwright`, `rembg` (`u2netp`) | Carousel slide rendering, WebP/PNG compression, SVG-to-raster, browser screenshots, subject background cutout | Native Rust/C++ bindings (`sharp`, `@napi-rs/canvas`) render carousels quickly without headless Chrome overhead. | GPU ONNX runtime for `rembg` on heavy batch cutout workloads. |
| **Multilingual TTS** | **Gemini TTS** (host `/workspace/.tts.sock`), **Piper ONNX** (6+ baked voices: US/UK/Indian Hindi `rohan` etc.), **Edge-TTS** | High-quality natural Hindi/Hinglish/English/Indian-accent voiceovers with automatic language detection & fallback | Hybrid socket + local offline ONNX ensures renders never stall if a free TTS endpoint throttles. | **ElevenLabs / Cartesia** streaming WebSocket tier for ultra-low-latency voice cloning Pro add-on. |
| **STT, Alignment & Audio AI** | `faster-whisper` (`base` INT8), `DeepFilterNet3` (`0.5.6`), `pyannote.audio` (`4.x`), `wav2vec2` (`align-worker`) | Word-level subtitle timestamps, voice isolation/denoising, speaker diarization (`diarize-worker`), forced alignment | Runs locally on CPU with low latency and zero per-minute transcription bills. | Move `faster-whisper` & `pyannote` to Spot GPU nodes (`g4dn.xlarge`) if concurrent transcription >10 streams/min. |
| **Trend Scraping & Media DL** | `yt-dlp-exec` (`^1.0.2`), `scrapling` (`0.5`), `ddgs`, `youtube-transcript-api`, `searxng` | URL import (`3/user` max concurrent), SSRF-checked social extraction, live news/trend research (`trend-worker`) | Resilience against anti-bot shifts + transcript extraction without expensive paid APIs. | Residential rotating proxy pool if YouTube/Instagram aggressively rate-limits EC2 IP ranges. |

### 3.6 Security, Billing, Storage, Notifications, Testing & CI/CD

| Layer | Tool / Library (Verified Version) | Purpose in Trimqa | Why Good Right Now | Stronger Alternative & When to Upgrade |
| :--- | :--- | :--- | :--- | :--- |
| **Object Storage & CDN** | Cloudflare R2 (`@aws-sdk/client-s3@^3.750.0`, `@aws-sdk/lib-storage@^3.750.0`) | Zero-egress storage (`2 GB/user` Library quota), presigned direct mobile PUT/GET, HLS segment serving | **Zero egress fees** is massive for HLS streaming & large 500 MB video reference assets compared to AWS S3 (`$0.09/GB`). | Keep Cloudflare R2; put a dedicated Cloudflare custom domain Cache Rule in front for edge-cached HLS segments. |
| **Security & Auth** | `helmet` (`^8.0.0`), `jsonwebtoken` (`^9.0.2`), `express-rate-limit` (`^7.5.0` + Redis store), `nodemailer` (`^11.3.0`), `aes-256-gcm` vault | Purpose-tagged JWTs (`access`/`signup`/`password_reset`), Redis session revocation, SSRF IP validator, encrypted OAuth bundles | Prevents cross-tenant leaks, token confusion, ReDoS, SSRF (`169.254.169.254`), and credential exposure. | Add AWS WAF in front of ALB for Layer-7 DDoS filtering at public scale. |
| **Payments & Billing** | `180 Pay` WebView Sovereign Checkout + `SocialBillingService` + `BillingSettledSession` ledger | ₹1,499/mo pass, custom day passes, reusable **Extra Project Slots**, atomic credit metering & trial gating | Atomic DB transactions + settled session cache eliminate double-minting and replay attacks (`03_billing_slot_race_breaker`). | Integrate native **Razorpay / Cashfree / Stripe webhooks** + **Google Play Billing** for automated recurring auto-pay mandates. |
| **Push Notifications** | `fcm.service.ts` (Google OAuth2 JWT + FCM HTTP v1 API) | Real-time notifications (`Render ready/failed`, `Trial expiring`, `Media processed`, `Calendar retry`) | Direct lightweight HTTP v1 client avoids heavy `firebase-admin` memory overhead. | Keep; optionally batch via FCM multicast/topic batches for broadcast campaigns. |
| **Testing, Scaling & CI/CD** | Node `node --test`, Flutter `flutter test`, **Grafana `k6`**, GitHub Actions (`.github/workflows/pipeline.yml`), **AWS ECR** (`trimqa-render-sandbox:latest`), **AWS EC2 Auto Scaling** (`trimqa-render-workers-asg`, `trimqa-render-worker-lt`, SSM `/trimqa/worker/env`) | Unified CI, `k6` probes, pre-built ECR sandbox pulls, IMDSv2 2-min Spot drain watcher, off-peak Standby Worker auto-stop, and demand/evening-driven Worker #3+ Spot ASG (`0–16` nodes) | Reproducible deployments, `$0/hr` idle compute off-peak, and zero-rewrite queue-driven Worker #3+ burst scaling | Add AWS ALB + ElastiCache Redis when API instances scale `>= 2`. |

---

## 4. Summary Assessment of the Stack

1. **Architecture Fit:** Strong fit for an AI-heavy SaaS at early-to-mid scale. Ephemeral Docker sandboxes on dedicated compute nodes (`2 × c6i.xlarge`) cleanly protect the API/DB tier from untrusted AI-generated code and Chromium/FFmpeg memory spikes.
2. **Cost Efficiency:** Running Cloudflare R2 (zero egress), Redis Lua rate/spend guards (avoiding Kafka JVM RAM), and BYOK/OAuth sandbox CLIs keeps unit economics sustainable while `media-worker` + `url-import` offload keeps the `t3.medium` API tier responsive.
3. **Where the Stack vs. Infrastructure Splits:** None of Trimqa's ceilings come from TypeScript, Flutter, Redis, or Docker being "too slow" — capacity scales linearly with Postgres tier (`db.t4g.medium` + RDS Proxy), number of `c6i.xlarge` worker nodes (`4` parallel renders across 2 nodes today; expandable via Spot quota `L-34B43A08`), and horizontal API instances behind an ALB, detailed with exact `k6` and live probe metrics in [PERFORMANCE_AND_CAPACITY_REPORT.md](file:///c:/Users/saavi/Desktop/Trimqa/docs/PERFORMANCE_AND_CAPACITY_REPORT.md).
