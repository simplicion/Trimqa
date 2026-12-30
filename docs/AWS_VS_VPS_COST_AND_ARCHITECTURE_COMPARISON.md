# Trimqa / 180 Social Studio — AWS Cloud vs. Virtual Private Server (VDS/VPS) Decision & Cost Report

**Prepared:** `2026-12-30`  
**Scope:** Real side-by-side comparison between Trimqa's **current live AWS multi-node infrastructure** (`18.204.239.69` + `44.206.23.177` + `32.200.237.126` + RDS Proxy + Spot ASG) and the **single India DServer VDS (`165.99.53.223` / `DSH-DC-IND-62INT78C-Custom`)**, plus a **Hybrid VDS + AWS Burst** middle path. All specs and prices are verified from live AWS queries and your DServer billing invoice.

---

## 1. Executive Verdict — Which Should You Choose?

| Current Stage | Best Choice | Why |
| :--- | :--- | :--- |
| **`0 – 150` Paid Users** *(Pre-revenue / early traction / minimizing monthly burn)* | **Single VDS (`165.99.53.223`) or Upgraded 16 GB India VPS** + **Cloudflare R2 daily backups** | Cuts monthly server spend by **`~89%–93%`** (**`₹2,005/mo`** vs **`₹17,800–₹28,900/mo`**), saving `₹16,000–₹26,000/month` in fixed AWS compute/RDS Proxy overhead while handling ~10–20 renders/hour (`1` render at a time). |
| **`150 – 500+` Paid Users** *(Paying subscribers generating `₹2.2L–₹7.5L+/mo` revenue)* | **Stay on Multi-Node AWS (Spot ASG + RDS Proxy)** | Once you have even **20–30 paying users (`₹30,000–₹45,000/mo`)**, AWS already pays for itself easily while giving **`4` to `30+` parallel 2D renders**, **0-downtime DB/Worker isolation**, **Spot Auto Scaling (`trimqa-render-workers-asg`)**, and **no Chromium OOM crashing your database**. |
| **Best Capital-Efficient Scale Model** | **Hybrid: 16 GB India VDS Anchor + AWS Spot Burst (`ap-south-1`)** | Always-on fixed cost stays tiny (**`~₹3,500–₹6,000/mo`**) with zero RDS Proxy bill, while `c6a.2xlarge` Spot burst nodes spin up **only during 6:00 PM peaks** for **~₹14–₹15/node/hour**. |

---

## 2. Exact Hardware & Architecture Comparison

| Component | Current Live AWS Multi-Node Cluster | Single DServer VDS (`165.99.53.223`) |
| :--- | :--- | :--- |
| **Plan / Type** | `t3.medium` API + `db.t4g.medium` RDS (+ Proxy) + `2 × c6i.xlarge` Workers + Spot ASG (`0–16` extra) | `Custom VDS Server (DSH-DC-IND-62INT78C-Custom)`, India DC |
| **Total vCPUs** | **12 vCPUs active today** (`2` API + `2` RDS + `8` Workers), elastic up to **76+ vCPUs** via ASG | **4 vCPUs fixed** (Intel Xeon Gold 6278C @ `2.60 GHz`, KVM) |
| **Total RAM** | **~23.3 GiB RAM** (`3.7` API + `4.0` RDS + `7.6 + 7.6` Workers) | **7,941 MiB (~7.75 GiB) RAM** shared across **all** services + requires `8 GB` swap |
| **SSD / Storage** | `29 GB + 67 GB + 48 GB + 20 GB RDS` = **`~164 GB gp3`** + Cloudflare R2 | **`150 GB` local SSD (`360 MB/s`)** + Cloudflare R2 |
| **Docker / Sandbox Isolation** | Dedicated compute hosts (`c6i.xlarge`); untrusted AI code & Chromium never share CPU/RAM with Postgres or API | All on 1 VM (`Postgres + Redis + API + Trend Worker + Media HLS + Docker Sandbox` share the exact same 7.75 GiB RAM) |
| **Concurrent 2D Renders** | **`4` renders simultaneously today** (`40–80 videos/hr`), scaling automatically to **`30+` via Spot ASG** once quota approves | **`1` render at a time** (`MAX_CONCURRENT_RENDERS=1` strictly needed on 8 GB RAM -> `~10–15 videos/hr`) |
| **Concurrent Media HLS / URL Import** | **`4` parallel workers** offloaded off API node | **`1` worker** sharing CPU with API & DB (`MEDIA_WORKER_CONCURRENCY=1`) |
| **Auto Scaling** | **Yes** (`WorkerAutoscalerService` + AWS ASG `trimqa-render-workers-asg` + off-peak Standby stop) | **No** — vertical upgrade only (manual server upgrade or adding separate worker servers later) |
| **Database Safety & HA** | Managed AWS RDS (`db.t4g.medium`) + automated AWS snapshots + point-in-time recovery + RDS Proxy | Self-hosted Postgres on same disk (`must` push daily `pg_dump` to Cloudflare R2 to avoid total data loss if disk fails) |

---

## 3. Exact Monthly Cost Comparison (AWS vs. Single VDS)

*(AWS rates in `us-east-1`, converted at **₹93.70 / USD**. DServer price from your live billing invoice.)*

### 3.1 Current AWS Monthly Bills (3 Scenarios)

| Cost Line Item | AWS **24/7 Right Now** *(Worker #2 On-Demand)* | AWS **With Auto-Stop + Spot Quota** *(Worker #2 runs 18:00–23:30 IST Peak Only)* | AWS **Off-Peak Anchor Only** *(1 Worker idle mode)* |
| :--- | :---: | :---: | :---: |
| API + Redis (`t3.medium`, `730h × $0.0416`) | `$30.37` (`₹2,846`) | `$30.37` (`₹2,846`) | `$30.37` (`₹2,846`) |
| Worker #1 Anchor (`c6i.xlarge` Spot, `730h × $0.0822`) | `$60.01` (`₹5,623`) | `$60.01` (`₹5,623`) | `$60.01` (`₹5,623`) |
| Worker #2 Standby (`c6i.xlarge`) | `$124.10` (`₹11,628`) *(On-Demand 24/7)* | **`$13.73` (`₹1,287`)** *(Spot ~167h/mo evening peak + `$4` idle EBS)* | `$4.00` (`₹375`) *(Stopped, EBS only)* |
| AWS RDS `db.t4g.medium` (`$0.065/hr` + `20 GB gp3`) | `$49.75` (`₹4,662`) | `$49.75` (`₹4,662`) | `$49.75` (`₹4,662`) |
| AWS RDS Proxy (`2 vCPU × $0.015/hr × 730h`) | `$21.90` (`₹2,052`) | `$21.90` (`₹2,052`) | `$21.90` (`₹2,052`) |
| EBS `gp3` Root Disks + R2 + AWS ECR + SSM (`$0.05` Adv) | `~$15–$22` (`₹1,405–₹2,061`) | `~$15–$22` (`₹1,405–₹2,061`) | `~$11–$18` (`₹1,030–₹1,687`) |
| **Total Monthly AWS Infrastructure** | **`~$301 – $308` (`₹28,200 – ₹28,900/mo`)** | **`~$195 – $202` (`₹18,270 – ₹18,930/mo`)** | **`~$177 – $184` (`₹16,580 – ₹17,240/mo`)** |

### 3.2 Virtual Private Server / VDS (`165.99.53.223`) Monthly Bills

| Cost Line Item | Single DServer VDS (`8 GB / 4 vCPU`) | Larger Single VPS (`16–32 GB / 8 vCPU` typical) |
| :--- | :---: | :---: |
| Compute Server (`DSH-DC-IND-62INT78C-Custom`) | **`₹1,699.00`** base (**`₹2,004.82` incl. 18% GST**) | `~₹3,500 – ₹6,000` (est. India KVM tier) |
| PostgreSQL 16 + Redis 7 + Connection Pooling | **`₹0`** *(runs locally on same VM)* | **`₹0`** *(local Postgres/PgBouncer + Redis)* |
| Cloudflare R2 Storage (`10 GB` free, then `₹1.73/GB-mo`, **`$0` egress**) + Backups | **`₹0 – ₹500`** | **`₹0 – ₹1,000`** |
| Cloudflare DNS + SSL | **`₹0`** | **`₹0`** |
| **Total Monthly VPS Infrastructure** | **`~₹2,005 – ₹2,505 / month`** (`~$21–$27/mo`) | **`~₹3,500 – ₹7,000 / month`** (`~$37–$75/mo`) |

> **Direct Cash Savings vs. Current AWS:** Moving everything onto `165.99.53.223` saves **`~₹16,000 to ₹26,800 per month`** (`~88% – 93%` cheaper infra bill) before scaling past `100–150` heavy users.

---

## 4. Real Drawbacks & Operational Risks of Both Options

### Drawbacks of Moving to the Single 8 GB VDS (`165.99.53.223`)
1. **No Fault Isolation (Blast Radius = 100%):**
   - If the AI Director sandbox runs a memory-heavy Chromium/Remotion/Blender scene on the same 8 GB host as Postgres and Express, memory pressure (`swap` thrashing) slows API logins, fails webhooks, or drops DB queries.
2. **4× Lower Render Speed Right Now (`1` concurrent render vs `4`):**
   - `1` render at a time means **`~10–15 videos/hour`** max (`20` users clicking Render at 6:00 PM wait **`1.3 – 2 hours`** instead of `15–30 minutes`).
3. **Zero Automatic Scaling During Viral Spikes:**
   - You cannot spin up 10–30 burst servers at 6:00 PM on a single fixed VDS. Adding capacity requires manual server setup or wiring remote workers later.
4. **No Managed Backups / Single-Point-of-Failure + Provider Support Risk:**
   - If DServer hardware fails, DDoS hits IP `165.99.53.223`, or an invoice is delayed (`₹2,004.82` overdue disables the VM), **everything goes offline simultaneously** (API, DB, Redis, Workers). Daily `pg_dump` -> Cloudflare R2 is mandatory.
5. **Higher Latency Between India VDS & US Services (Minor):**
   - `us-east-1` third-party AI APIs (OpenAI/Anthropic/Cloudflare R2 US-bucket if used) add ~150–230ms roundtrip from India DC compared to `us-east-1` AWS, though Indian users get faster `~20–50ms` API response times!

### Drawbacks of Staying on AWS
1. **Much Higher Fixed Floor Even at `0` Users (`~₹16.5k–₹28.9k/mo`):**
   - RDS `db.t4g.medium` (`₹4,662`) + RDS Proxy (`₹2,052`) + 24/7 API (`₹2,846`) + Anchor `c6i.xlarge` (`₹5,623`) cost **`~₹16,600+/mo` even if you only have 5 users**. *(If you don't have AWS Activate Credits covering bills yet, this is noticeable fixed burn.)*
2. **Billing Complexity & Data Transfer Surprise Risk:**
   - AWS bills separately for EC2, Spot, EBS `gp3`, RDS, RDS Proxy, Elastic IPs when idle, SSM Advanced (`$0.05`), and NAT/inter-AZ/egress traffic (`$0.09/GB` outside R2).
3. **vCPU Spot Quota Friction (`L-34B43A08`):**
   - Scaling Worker #3+ requires AWS Quota approval (`8 -> 32+ vCPUs`, Case `179863825500650` pending), whereas bare-metal/VPS providers hand out vCPUs with zero ticket wait.

---

## 5. Recommended Decision Matrix for You Right Now

- **Choose the Single VDS (`165.99.53.223`) right now IF:**
  - You currently have **`< 50` active paying users** (or are still onboarding beta creators), don't have AWS credits covering the `₹18k–₹29k/mo` AWS bill, and `1` render at a time (`~10–15 videos/hr`) is enough while validating sales.
  - **Mandatory safeguard if using VDS:** Set `MAX_CONCURRENT_RENDERS=1`, add `8 GB` swap, settle the `₹2,004.82` invoice, change the exposed root password immediately, and automate daily `pg_dump` -> Cloudflare R2!
- **Stay on Multi-Node AWS right now IF:**
  - You ALREADY have **AWS credits covering this `$200–$300/mo` bill** OR already have **`30–100+` paying users at `₹1,500/mo`** (`₹45,000–₹1,50,000/mo` revenue easily covers `₹18k–₹29k/mo` AWS while protecting database reliability and scaling automatically via `trimqa-render-workers-asg`).
- **Best Upgrade Path as You Grow:**
  - Start lean (or keep AWS if funded/credited) -> as evening concurrent renders grow past `1` host, run **`API + Postgres + Redis` on a 16 GB India VPS (~₹3.5k–₹5k/mo)** and attach **AWS `ap-south-1` Spot render workers** only from `18:00–23:30 IST` so you get **VPS-level fixed bills (`₹5k/mo`) + AWS-level burst power**!
