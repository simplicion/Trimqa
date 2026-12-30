import http from 'k6/http';
import { check } from 'k6';
import encoding from 'k6/encoding';
import crypto from 'k6/crypto';

const BASE = __ENV.K6_BASE_URL || 'http://127.0.0.1:4099';
const JWT_SECRET = 'k6_harness_jwt_secret_trimqa_2026';

function signJwt(payload) {
  const b64u = (str) =>
    encoding.b64encode(str, 'rawurl');
  const h = b64u(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const p = b64u(JSON.stringify({ ...payload, iat: Math.floor(Date.now() / 1000), exp: Math.floor(Date.now() / 1000) + 900 }));
  const sig = encoding.b64encode(crypto.hmac('sha256', JWT_SECRET, `${h}.${p}`, 'binary'), 'rawurl');
  return `${h}.${p}.${sig}`;
}

export const options = {
  scenarios: {
    auth_security_matrix: {
      executor: 'per-vu-iterations',
      vus: 1,
      iterations: 1,
      maxDuration: '30s',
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
  http.post(`${BASE}/__harness/seed-otp`, JSON.stringify({ email: 'otpbreaker@trimqa.test' }), {
    headers: { 'Content-Type': 'application/json' },
  });
  const u0 = JSON.parse(http.get(`${BASE}/__harness/token/0`).body);
  const u1 = JSON.parse(http.get(`${BASE}/__harness/token/1`).body);
  return { u0, u1 };
}

export default function (data) {
  // 1) Token Purpose Confusion: signupToken & resetToken MUST be rejected (401) by protect()
  const signupToken = signJwt({ purpose: 'email_signup', email: data.u0.email, verified: true });
  const resetToken = signJwt({ purpose: 'password_reset', email: data.u0.email, verified: true });

  check(
    http.get(`${BASE}/api/v1/social-media/projects`, { headers: { Authorization: `Bearer ${signupToken}` } }),
    { 'signupToken rejected with 401': (r) => r.status === 401 },
  );
  check(
    http.get(`${BASE}/api/v1/social-media/projects`, { headers: { Authorization: `Bearer ${resetToken}` } }),
    { 'resetToken rejected with 401': (r) => r.status === 401 },
  );

  // 2) Unknown/Revoked SID must NOT auto-rehydrate when Redis is ready!
  const zombieSidToken = signJwt({ id: data.u0.userId, email: data.u0.email, purpose: 'access', sid: 'unknown_evicted_sid_999' });
  check(
    http.get(`${BASE}/api/v1/social-media/projects`, { headers: { Authorization: `Bearer ${zombieSidToken}` } }),
    { 'unknown/evicted sid rejected with 401 SESSION_REVOKED': (r) => r.status === 401 },
  );

  // 3) Cross-User VideoStudioService.saveProject hijack MUST be rejected (403)
  const studioId = 'shared_studio_proj_1';
  const ownerSave = http.post(
    `${BASE}/__harness/video-studio/save`,
    JSON.stringify({ id: studioId, name: 'User0 Project' }),
    { headers: { Authorization: `Bearer ${data.u0.token}`, 'Content-Type': 'application/json' } },
  );
  check(ownerSave, { 'owner saves studio project 200': (r) => r.status === 200 });

  const hijackSave = http.post(
    `${BASE}/__harness/video-studio/save`,
    JSON.stringify({ id: studioId, name: 'Hijacked!' }),
    { headers: { Authorization: `Bearer ${data.u1.token}`, 'Content-Type': 'application/json' } },
  );
  check(hijackSave, { 'cross-user saveProject hijack blocked 403': (r) => r.status === 403 });

  // 4) Cross-Tenant IDOR: user 1 reading user 0 projectId must fail (402/404)
  const idorProj = http.get(`${BASE}/api/v1/social-media/projects/${data.u0.projectId}`, {
    headers: { Authorization: `Bearer ${data.u1.token}` },
  });
  check(idorProj, { 'cross-tenant project read blocked': (r) => r.status === 402 || r.status === 403 || r.status === 404 });

  // 5) OTP brute-force (>5 bad attempts locks & returns 429)
  let got429 = false;
  for (let attempt = 1; attempt <= 7; attempt++) {
    const r = http.post(
      `${BASE}/api/auth/signup/verify-otp`,
      JSON.stringify({ email: 'otpbreaker@trimqa.test', otp: `00000${attempt}` }),
      { headers: { 'Content-Type': 'application/json' } },
    );
    if (r.status === 429) got429 = true;
  }
  check(null, { 'OTP brute force locked with 429': () => got429 });

  // 6) Login brute-force rate limit (>15 attempts/min triggers 429)
  let login429 = false;
  for (let i = 0; i < 18; i++) {
    const r = http.post(
      `${BASE}/api/auth/login`,
      JSON.stringify({ email: data.u0.email, password: 'WrongPassword123!' }),
      { headers: { 'Content-Type': 'application/json' } },
    );
    if (r.status === 429) login429 = true;
  }
  check(null, { 'Login brute force throttled with 429': () => login429 });
}
