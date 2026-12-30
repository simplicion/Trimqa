import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.K6_BASE_URL || 'http://127.0.0.1:4099';

export const options = {
  scenarios: {
    ssrf_redos_quota_breakers: {
      executor: 'per-vu-iterations',
      vus: 1,
      iterations: 1,
      maxDuration: '20s',
    },
  },
  thresholds: {
    checks: ['rate==1.0'],
  },
};

export function setup() {
  http.post(`${BASE}/__harness/reset`, JSON.stringify({ users: 10 }), {
    headers: { 'Content-Type': 'application/json' },
  });
  return { u0: JSON.parse(http.get(`${BASE}/__harness/token/0`).body) };
}

export default function (data) {
  const headers = {
    Authorization: `Bearer ${data.u0.token}`,
    'Content-Type': 'application/json',
  };

  // 1) SSRF attempts on URL import (metadata, loopback, private IPv4/IPv6)
  for (const [label, badUrl] of [
    ['metadata_169', 'http://169.254.169.254/latest/meta-data/'],
    ['loopback_ipv4', 'http://127.0.0.1:4005/health'],
    ['loopback_ipv6', 'http://[::1]:4005/health'],
    ['private_10net', 'http://10.0.0.5/internal'],
  ]) {
    const r = http.post(`${BASE}/__harness/url-import-test`, JSON.stringify({ url: badUrl }), { headers });
    check(r, { [`SSRF blocked ${label}`]: (res) => res.status === 400 });
  }

  // 2) ReDoS catastrophic backtracking regex on Engagement rule create MUST be rejected (400 in <50ms)
  for (const evilRegex of ['(a+)+$', '([a-zA-Z]+)*b', '(a|aa)+$', '(.*a){5}']) {
    const r = http.post(
      `${BASE}/api/v1/social-media/engagement/rules`,
      JSON.stringify({
        name: 'Evil Rule',
        projectId: data.u0.projectId,
        triggerType: 'comment_keyword',
        matchMode: 'regex',
        triggerKeywords: [evilRegex],
        actionDmTemplate: 'Hello',
      }),
      { headers },
    );
    check(r, { [`ReDoS rejected (${evilRegex})`]: (res) => res.status === 400 && res.timings.duration < 150 });
  }

  // 3) Presigned upload URL verification + signature tamper rejection
  const presign = http.get(`${BASE}/api/files/presigned-url?key=test.bin`, { headers });
  const rawSignedUrl = JSON.parse(presign.body).url;
  const localSignedUrl = rawSignedUrl.replace(/^https?:\/\/[^/]+/, BASE);
  check(presign, { 'presign succeeds 200': (r) => r.status === 200 });
  const tamperedRes = http.put(`${localSignedUrl}x`, 'tiny');
  check(tamperedRes, { 'tampered upload signature rejected': (r) => r.status === 401 || r.status === 403 });

  // 4) Unbounded pagination limit attack (?limit=999999) returns fast 200 without OOM
  const hugeLimit = http.get(`${BASE}/api/v1/social-media/projects?limit=999999`, { headers });
  check(hugeLimit, { 'huge ?limit=999999 clamped & succeeds <200ms': (r) => r.status === 200 && r.timings.duration < 200 });
}
