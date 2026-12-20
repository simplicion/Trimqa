import crypto from 'crypto';
import fs from 'fs';
import { listDevices, setDevicePushToken } from '../../api/v1/desktop/desktop-device';

interface ServiceAccountCreds {
  project_id: string;
  client_email: string;
  private_key: string;
}

let cachedOAuthToken: { token: string; expiresAtMs: number } | null = null;

function loadServiceAccount(): ServiceAccountCreds | null {
  try {
    const inline = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    if (inline && inline.trim().startsWith('{')) {
      const parsed = JSON.parse(inline);
      if (parsed.project_id && parsed.client_email && parsed.private_key) {
        return {
          project_id: String(parsed.project_id),
          client_email: String(parsed.client_email),
          private_key: String(parsed.private_key).replace(/\\n/g, '\n'),
        };
      }
    }

    const credPath = process.env.GOOGLE_APPLICATION_CREDENTIALS;
    if (credPath && fs.existsSync(credPath)) {
      const parsed = JSON.parse(fs.readFileSync(credPath, 'utf8'));
      if (parsed.project_id && parsed.client_email && parsed.private_key) {
        return {
          project_id: String(parsed.project_id),
          client_email: String(parsed.client_email),
          private_key: String(parsed.private_key).replace(/\\n/g, '\n'),
        };
      }
    }

    const pid = process.env.FIREBASE_PROJECT_ID;
    const email = process.env.FIREBASE_CLIENT_EMAIL;
    const pk = process.env.FIREBASE_PRIVATE_KEY;
    if (pid && email && pk) {
      return {
        project_id: pid,
        client_email: email,
        private_key: pk.replace(/\\n/g, '\n'),
      };
    }
  } catch (err: any) {
    console.warn('[FCM] Failed loading Firebase service account:', err?.message);
  }
  return null;
}

export function isFcmConfigured(): boolean {
  return Boolean(loadServiceAccount() || process.env.FCM_SERVER_KEY);
}

function base64Url(input: Buffer | string): string {
  return Buffer.from(input)
    .toString('base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
}

async function getAccessToken(creds: ServiceAccountCreds): Promise<string> {
  if (cachedOAuthToken && cachedOAuthToken.expiresAtMs > Date.now() + 60_000) {
    return cachedOAuthToken.token;
  }
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64Url(
    JSON.stringify({
      iss: creds.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    }),
  );
  const unsigned = `${header}.${claim}`;
  const signer = crypto.createSign('RSA-SHA256');
  signer.update(unsigned);
  const sig = base64Url(signer.sign(creds.private_key));
  const assertion = `${unsigned}.${sig}`;

  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });
  const body: any = await res.json().catch(() => null);
  if (!res.ok || !body?.access_token) {
    throw new Error(body?.error_description || body?.error || `OAuth token exchange HTTP ${res.status}`);
  }
  cachedOAuthToken = {
    token: String(body.access_token),
    expiresAtMs: Date.now() + (Number(body.expires_in) || 3600) * 1000,
  };
  return cachedOAuthToken.token;
}

export async function sendPushToUser(opts: {
  companyId: string;
  userId: string;
  title: string;
  body: string;
  data?: Record<string, string>;
}): Promise<{ sent: number; failed: number; targetDevices: number; error?: string }> {
  const devices = await listDevices(opts.companyId, opts.userId);
  const targets = devices.filter((d) => d.push?.token && d.push.provider === 'fcm');
  if (targets.length === 0) {
    return { sent: 0, failed: 0, targetDevices: 0, error: 'NO_REGISTERED_DEVICE' };
  }

  const creds = loadServiceAccount();
  const legacyKey = process.env.FCM_SERVER_KEY;
  if (!creds && !legacyKey) {
    return { sent: 0, failed: targets.length, targetDevices: targets.length, error: 'FCM_NOT_CONFIGURED' };
  }

  let sent = 0;
  let failed = 0;
  let lastError: string | undefined;

  if (creds) {
    const accessToken = await getAccessToken(creds);
    const endpoint = `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(creds.project_id)}/messages:send`;
    for (const dev of targets) {
      try {
        const res = await fetch(endpoint, {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${accessToken}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            message: {
              token: dev.push!.token,
              notification: { title: opts.title, body: opts.body },
              ...(opts.data ? { data: opts.data } : {}),
              android: { priority: 'high' },
            },
          }),
        });
        if (res.ok) {
          sent++;
        } else {
          failed++;
          const errBody: any = await res.json().catch(() => null);
          lastError = errBody?.error?.message || `HTTP ${res.status}`;
          if (res.status === 404 || JSON.stringify(errBody || {}).includes('UNREGISTERED')) {
            await setDevicePushToken({ companyId: opts.companyId, userId: opts.userId, deviceId: dev.deviceId, token: null }).catch(() => {});
          }
        }
      } catch (e: any) {
        failed++;
        lastError = e?.message || 'Push dispatch failed';
      }
    }
  } else if (legacyKey) {
    for (const dev of targets) {
      try {
        const res = await fetch('https://fcm.googleapis.com/fcm/send', {
          method: 'POST',
          headers: {
            Authorization: `key=${legacyKey}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            to: dev.push!.token,
            notification: { title: opts.title, body: opts.body },
            data: opts.data || {},
            priority: 'high',
          }),
        });
        const body: any = await res.json().catch(() => null);
        if (res.ok && (body?.success ?? 1) > 0) {
          sent++;
        } else {
          failed++;
          lastError = body?.results?.[0]?.error || `HTTP ${res.status}`;
        }
      } catch (e: any) {
        failed++;
        lastError = e?.message || 'Legacy FCM dispatch failed';
      }
    }
  }

  return { sent, failed, targetDevices: targets.length, ...(lastError ? { error: lastError } : {}) };
}
