import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.K6_BASE_URL || 'http://127.0.0.1:4099';

export const options = {
  batchPerHost: 2,
  scenarios: {
    app_open_1000_users: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '5s', target: 250 },
        { duration: '8s', target: 1000 },
        { duration: '12s', target: 1000 },
        { duration: '3s', target: 0 },
      ],
      gracefulRampDown: '3s',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.005'], // <0.5% error rate
    checks: ['rate>0.995'],
    'http_req_duration{warm:true}': ['p(95)<250'],
  },
};

export function setup() {
  http.post(`${BASE}/__harness/reset`, JSON.stringify({ users: 1000 }), {
    headers: { 'Content-Type': 'application/json' },
  });
  const users = [];
  // Pre-fetch tokens for all 1,000 simulated users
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
  const idx = (__VU - 1) % data.users.length;
  const u = data.users[idx];
  const headers = { Authorization: `Bearer ${u.token}` };

  // Tag warm subsequent iterations (`__ITER > 0`) vs first-ever cold open so we measure both cleanly
  const tags = { warm: __ITER > 0 ? 'true' : 'false' };
  const responses = http.batch([
    ['GET', `${BASE}/api/auth/me`, null, { headers, tags }],
    ['GET', `${BASE}/api/v1/social-media/billing/status`, null, { headers, tags }],
    ['GET', `${BASE}/api/v1/social-media/projects`, null, { headers, tags }],
    ['GET', `${BASE}/api/v1/social-media/projects/${u.projectId}/platform-summaries`, null, { headers, tags }],
    ['GET', `${BASE}/api/v1/social-media/projects/${u.projectId}/dashboard`, null, { headers, tags }],
    ['GET', `${BASE}/api/v1/social-media/notifications?projectId=${u.projectId}&limit=25`, null, { headers, tags }],
    ['GET', `${BASE}/api/v1/video-agent/jobs?projectId=${u.projectId}&grouped=true&limit=25`, null, { headers, tags }],
  ]);

  for (const res of responses) {
    check(res, {
      'status is 200': (r) => r.status === 200,
    });
  }
  sleep(0.05);
}

export function teardown() {
  const stats = http.get(`${BASE}/__harness/stats`);
  console.log(`\n[k6-01 metrics] ${stats.body}\n`);
}
