process.env.NODE_ENV = 'test';
process.env.REDIS_URL = 'redis://127.0.0.1:1';
process.env.DESKTOP_DEVICE_JWT_SECRET = 'unit-test-secret-unit-test-secret-1234';

import test, { before } from 'node:test';
import assert from 'node:assert/strict';

let d: typeof import('./desktop-device');
before(async () => {
  d = await import('./desktop-device');
});

let seq = 0;
const pushToken = () => `fcm-${'x'.repeat(40)}-${Date.now()}-${seq++}`;
const pushOf = async (userId: string, deviceId: string) =>
  (await d.listDevices(userId)).find((x) => x.deviceId === deviceId)?.push;

test("registering a push token already attached to another user's device detaches it there", async () => {
  const token = pushToken();
  const a = await d.registerDevice({ userId: 'alice', platform: 'android' });
  await d.setDevicePushToken({ userId: 'alice', deviceId: a.deviceId, provider: 'fcm', token });
  assert.equal((await pushOf('alice', a.deviceId))?.token, token);

  const b = await d.registerDevice({ userId: 'bob', platform: 'android' });
  await d.setDevicePushToken({ userId: 'bob', deviceId: b.deviceId, provider: 'fcm', token });
  assert.equal(await pushOf('alice', a.deviceId), undefined, "alice's device no longer holds the token");
  assert.equal((await pushOf('bob', b.deviceId))?.token, token);
  assert.ok((await d.listDevices('alice')).some((x) => x.deviceId === a.deviceId), 'the device itself is kept');
});

test('a device replacing its own token does not touch other devices; the old token is released', async () => {
  const t1 = pushToken();
  const t2 = pushToken();
  const a = await d.registerDevice({ userId: 'carol', platform: 'ios' });
  await d.setDevicePushToken({ userId: 'carol', deviceId: a.deviceId, provider: 'apns', token: t1 });
  await d.setDevicePushToken({ userId: 'carol', deviceId: a.deviceId, provider: 'apns', token: t2 });
  const b = await d.registerDevice({ userId: 'dave', platform: 'ios' });
  await d.setDevicePushToken({ userId: 'dave', deviceId: b.deviceId, provider: 'apns', token: t1 });
  assert.equal((await pushOf('carol', a.deviceId))?.token, t2);
});

test('revoking a device releases its push token; clearDevicePushOnLogout clears it', async () => {
  const token = pushToken();
  const a = await d.registerDevice({ userId: 'erin', platform: 'android' });
  await d.setDevicePushToken({ userId: 'erin', deviceId: a.deviceId, provider: 'fcm', token });
  assert.equal(await d.revokeDevice('erin', a.deviceId), true);

  const b = await d.registerDevice({ userId: 'erin', platform: 'android' });
  await d.setDevicePushToken({ userId: 'erin', deviceId: b.deviceId, provider: 'fcm', token });
  assert.equal(await d.clearDevicePushOnLogout({ userId: 'erin', deviceId: b.deviceId }), true);
  assert.equal(await pushOf('erin', b.deviceId), undefined);
  assert.equal(await d.clearDevicePushOnLogout({ userId: 'erin', deviceId: 'unknown' }), false);
});
