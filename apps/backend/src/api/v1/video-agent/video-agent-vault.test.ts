import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { test } from 'node:test';
import {
    VaultDecryptionError,
    decryptCredentialBundle,
    encryptCredentialBundle,
    maskAccountLabel,
} from './video-agent-vault';
import { extractAccountIdentityFromBundle, sanitizeAccountLabel } from './video-agent-identity';

// Ephemeral test-only key generated at runtime (zero hardcoded secrets)
process.env.VIDEO_AGENT_VAULT_KEY = crypto.randomBytes(32).toString('hex');
process.env.VIDEO_AGENT_VAULT_KEY_ID = 'test-v1';

test('encrypt/decrypt round-trip succeeds for owning user', () => {
    const aad = { userId: 'user_alice', provider: 'ANTIGRAVITY' };
    const payload = { sessionJson: '{"ok":true}', linkedAt: '2026-12-25T00:00:00Z' };
    const { encrypted, keyId } = encryptCredentialBundle(payload, aad);

    assert.equal(keyId, 'test-v1');
    assert.ok(!encrypted.includes('{"ok":true}'));

    const decrypted = decryptCredentialBundle(encrypted, aad);
    assert.deepEqual(decrypted, payload);
});

test('cross-user and cross-provider decryption fails', () => {
    const aliceAad = { userId: 'user_alice', provider: 'CLAUDE_CODE' };
    const { encrypted } = encryptCredentialBundle({ authCode: 'one-time-code' }, aliceAad);

    assert.throws(
        () => decryptCredentialBundle(encrypted, { userId: 'user_bob', provider: 'CLAUDE_CODE' }),
        VaultDecryptionError
    );
    assert.throws(
        () => decryptCredentialBundle(encrypted, { userId: 'user_alice', provider: 'ANTIGRAVITY' }),
        VaultDecryptionError
    );
});

test('maskAccountLabel masks emails and handles', () => {
    assert.equal(maskAccountLabel('alice@example.com'), 'al***@example.com');
    assert.equal(maskAccountLabel('a@example.com'), 'a***@example.com');
    assert.equal(maskAccountLabel('creatorhandle'), 'cre***');
    assert.equal(maskAccountLabel(null), null);
});

test('sanitizeAccountLabel keeps exact email/ID names and only masks accidental API tokens', () => {
    assert.equal(sanitizeAccountLabel('saavi@gmail.com'), 'saavi@gmail.com');
    assert.equal(sanitizeAccountLabel('Devin Workspace'), 'Devin Workspace');
    assert.equal(sanitizeAccountLabel('sk-ant-oat01-supersecret12345'), 'sk-***');
});

test('extractAccountIdentityFromBundle extracts emails/IDs for Antigravity, Claude, and Devin', () => {
    const idPayload = Buffer.from(JSON.stringify({ email: 'saavi.dev@gmail.com' })).toString('base64url');
    const fakeJwt = `hdr.${idPayload}.sig`;
    assert.equal(extractAccountIdentityFromBundle({ id_token: fakeJwt }), 'saavi.dev@gmail.com');
    assert.equal(
        extractAccountIdentityFromBundle({
            sessionJson: JSON.stringify({ oauthAccount: { emailAddress: 'claude.creator@gmail.com' } }),
        }),
        'claude.creator@gmail.com'
    );
    assert.equal(
        extractAccountIdentityFromBundle({
            credentialsToml: 'email = "devin.team@company.io"\norg_id = "org_42"',
        }),
        'devin.team@company.io'
    );
});
