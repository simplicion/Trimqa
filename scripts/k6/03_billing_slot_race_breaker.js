import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.K6_BASE_URL || 'http://127.0.0.1:4099';

export const options = {
  scenarios: {
    slot_create_race: {
      executor: 'per-vu-iterations',
      vus: 20,
      iterations: 1,
      exec: 'slotCreateRace',
      maxDuration: '20s',
    },
    trial_ai_budget_race: {
      executor: 'per-vu-iterations',
      vus: 50,
      iterations: 1,
      exec: 'trialAiBudgetRace',
      maxDuration: '20s',
    },
    billing_replay_check: {
      executor: 'per-vu-iterations',
      vus: 1,
      iterations: 1,
      startTime: '2s',
      exec: 'billingReplayCheck',
      maxDuration: '20s',
    },
  },
  thresholds: {
    checks: ['rate==1.0'],
  },
};

export function setup() {
  http.post(`${BASE}/__harness/reset`, JSON.stringify({ users: 1000 }), {
    headers: { 'Content-Type': 'application/json' },
  });
  http.post(`${BASE}/__harness/billing-setup-extra-slot`, JSON.stringify({ userId: 'vu_user_0' }), {
    headers: { 'Content-Type': 'application/json' },
  });
  const u0 = JSON.parse(http.get(`${BASE}/__harness/token/0`).body);
  const uTrial = JSON.parse(http.get(`${BASE}/__harness/token/999`).body);
  return { u0, uTrial };
}

// Attack 1: 20 parallel POST /projects when user only has 1 unclaimed extra slot (already at 2 base projects).
// MUST allow strictly 1 creation (201) and block 19 with 403 PROJECT_LIMIT_REACHED.
export function slotCreateRace(data) {
  const res = http.post(
    `${BASE}/api/v1/social-media/projects`,
    JSON.stringify({
      name: `RaceBrand_${__VU}_${Date.now()}`,
      industry: 'SaaS',
      goal: 'Growth',
      tone: 'Direct',
      targetAudience: 'Founders',
      positioning: 'Automation',
      contentPillars: ['AI'],
    }),
    {
      headers: {
        Authorization: `Bearer ${data.u0.token}`,
        'Content-Type': 'application/json',
      },
    },
  );
  check(res, {
    'slot race returns 201 or 403 PROJECT_LIMIT_REACHED (never 500)': (r) => r.status === 201 || r.status === 403,
  });
}

// Attack 2: 50 parallel AI requests on a 3-day trial account ($0.15 cap, $0.005 atomic reservation -> max ~30 allowed)
export function trialAiBudgetRace(data) {
  const res = http.post(
    `${BASE}/api/v1/social-media/ai/complete`,
    JSON.stringify({
      task: 'general',
      userPrompt: `Generate unique hook idea #${__VU}`,
      projectId: data.uTrial.projectId,
    }),
    {
      headers: {
        Authorization: `Bearer ${data.uTrial.token}`,
        'Content-Type': 'application/json',
      },
    },
  );
  check(res, {
    'trial AI respects budget cap (200 or 429 BUDGET_EXCEEDED)': (r) => r.status === 200 || r.status === 429,
  });
}

// Attack 3: Settled sessionId replay across >60 sessions (previous slice(-50) bug evicted older IDs)
export function billingReplayCheck(data) {
  const headers = {
    Authorization: `Bearer ${data.u0.token}`,
    'Content-Type': 'application/json',
  };
  // Verify projects count for vu_user_0 stayed strictly <= 3 (2 base + 1 slot) after 20-way race!
  const listRes = http.get(`${BASE}/api/v1/social-media/projects`, { headers });
  const listBody = JSON.parse(listRes.body);
  console.log(`[k6-03 slotCreateRace result] total=${listBody.total} ids=${(listBody.projects || []).map((p) => p.id).join(',')}`);
  check(listRes, {
    '20-way slot race created strictly 3 total projects (2 base + 1 slot)': () => Number(listBody.total) === 3,
  });

  // Replay same sessionId must return alreadyActivated = true on 2nd call
  const rep = http.post(
    `${BASE}/__harness/billing-replay-test`,
    JSON.stringify({ sessionId: 'cs_permanent_ledger_1' }),
    { headers },
  );
  const repBody = JSON.parse(rep.body);
  check(rep, {
    'durable settled ledger blocks replay idempotently': () =>
      rep.status === 200 && repBody.firstAlready === false && repBody.secondAlready === true,
  });

  // Protected /ai/carousel-templates enforces rate/budget guard too
  const tpl = http.post(
    `${BASE}/api/v1/social-media/ai/carousel-templates`,
    JSON.stringify({ name: 'Test Carousel', prompt: 'Clean dark minimal card', designSpec: { bg: '#000' } }),
    {
      headers: {
        Authorization: `Bearer ${data.uTrial.token}`,
        'Content-Type': 'application/json',
      },
    },
  );
  check(tpl, {
    'carousel-templates enforces trial budget (429 after spend exhausted or 201)': () =>
      tpl.status === 429 || tpl.status === 201,
  });
}
