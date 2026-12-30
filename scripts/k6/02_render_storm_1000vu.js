import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.K6_BASE_URL || 'http://127.0.0.1:4099';

export const options = {
  scenarios: {
    render_storm_1000_concurrent: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '2s', target: 1000 },
        { duration: '3s', target: 1000 },
      ],
      gracefulRampDown: '2s',
    },
  },
  thresholds: {
    'checks': ['rate>0.999'],
    'http_req_duration{kind:submit}': ['p(95)<1500'],
  },
};

export function setup() {
  http.post(`${BASE}/__harness/reset`, JSON.stringify({ users: 1000 }), {
    headers: { 'Content-Type': 'application/json' },
  });
  const users = [];
  const batchReqs = [];
  for (let i = 0; i < 1000; i++) {
    batchReqs.push(['GET', `${BASE}/__harness/token/${i}`]);
  }
  for (let off = 0; off < batchReqs.length; off += 100) {
    const resList = http.batch(batchReqs.slice(off, off + 100));
    for (const r of resList) {
      if (r.status === 200) users.push(JSON.parse(r.body));
    }
  }
  return { users };
}

export default function (data) {
  if (__ITER > 0) {
    sleep(0.5);
    return;
  }
  const idx = (__VU - 1) % data.users.length;
  const u = data.users[idx];
  const headers = {
    Authorization: `Bearer ${u.token}`,
    'Content-Type': 'application/json',
  };

  // All 1,000 users click Render Video concurrently
  const submitRes = http.post(
    `${BASE}/api/v1/video-agent/jobs`,
    JSON.stringify({
      projectId: u.projectId,
      prompt: `Explain 3 AI productivity automations for creator ${idx} in 45 seconds`,
      instructions: {
        inputMode: 'script',
        aspectRatio: '9:16',
        durationSec: 45,
        voiceMode: 'ai_voice',
        voiceId: 'ryan',
        useStockImages: false,
      },
    }),
    { headers, tags: { kind: 'submit' } },
  );

  check(submitRes, {
    'render queued 201 or backpressure 429 (never 500)': (r) => r.status === 201 || r.status === 429,
  });

  if (submitRes.status === 201) {
    const body = JSON.parse(submitRes.body);
    const pollRes = http.get(`${BASE}/api/v1/video-agent/jobs/${body.job.id}?projectId=${u.projectId}`, {
      headers,
      tags: { kind: 'poll' },
    });
    check(pollRes, {
      'poll queued job 200': (r) => r.status === 200,
    });
  }
}

export function teardown() {
  const fair = http.post(`${BASE}/__harness/test-fair-claim`);
  check(fair, {
    'fair claim skips saturated 60-job head & claims victim user 2': (r) => {
      const b = JSON.parse(r.body);
      return r.status === 200 && b.claimedJobId === 'victim_user_2_job' && b.claimedUserId === 'vu_user_2';
    },
  });
  const stats = http.get(`${BASE}/__harness/stats`);
  console.log(`\n[k6-02 metrics] ${stats.body} | fairClaim=${fair.body}\n`);
}
