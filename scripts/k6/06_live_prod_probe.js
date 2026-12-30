import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.K6_LIVE_URL || 'https://api.180workspace.com';

export const options = {
  scenarios: {
    live_prod_read_burst: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '2s', target: 40 },
        { duration: '6s', target: 60 },
        { duration: '2s', target: 0 },
      ],
      gracefulRampDown: '2s',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    checks: ['rate>0.99'],
    http_req_duration: ['p(95)<2500'],
  },
};

export default function () {
  const responses = http.batch([
    ['GET', `${BASE}/health`, null, { tags: { endpoint: 'health' } }],
    ['GET', `${BASE}/api/v1/social-media/billing/plans`, null, { tags: { endpoint: 'billing_plans' } }],
  ]);

  check(responses[0], {
    'live /health 200 healthy': (r) => r.status === 200 && r.body.includes('"status":"healthy"'),
  });
  check(responses[1], {
    'live /billing/plans 200 valid JSON': (r) => r.status === 200 && r.body.includes('pro_monthly'),
  });
  sleep(0.1);
}
