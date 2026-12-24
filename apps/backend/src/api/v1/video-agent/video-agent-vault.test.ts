import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { test } from 'node:test';
import {
    VaultDecryptionError,
    decryptCredentialBundle,
    encryptCredentialBundle,
    maskAccountLabel,
} from './video-agent-vault';

// Ephemeral test-only key generated at runtime (zero hardcoded secrets)
process.env.VIDEO_AGENT_VAULT_KEY = crypto.randomBytes(32).toString('hex');
process.env.VIDEO_AGENT_VAULT_KEY_ID = 'test-v1';

test('encrypt/decrypt round-trip succeeds for owning user', () => {
    const aad = { companyId: 'co_1', userId: 'user_alice', provider: 'ANTIGRAVITY' };
    const payload = { sessionJson: '{"ok":true}', linkedAt: '2026-12-25T00:00:00Z' };
    const { encrypted, keyId } = encryptCredentialBundle(payload, aad);

    assert.equal(keyId, 'test-v1');
    assert.ok(!encrypted.includes('{"ok":true}'));

    const decrypted = decryptCredentialBundle(encrypted, aad);
    assert.deepEqual(decrypted, payload);
});

test('cross-user, cross-company, and cross-provider decryption fails', () => {
    const aliceAad = { companyId: 'co_1', userId: 'user_alice', provider: 'CLAUDE_CODE' };
    const { encrypted } = encryptCredentialBundle({ authCode: 'one-time-code' }, aliceAad);

    assert.throws(
        () => decryptCredentialBundle(encrypted, { companyId: 'co_1', userId: 'user_bob', provider: 'CLAUDE_CODE' }),
        VaultDecryptionError
    );
    assert.throws(
        () => decryptCredentialBundle(encrypted, { companyId: 'co_2', userId: 'user_alice', provider: 'CLAUDE_CODE' }),
        VaultDecryptionError
    );
    assert.throws(
        () => decryptCredentialBundle(encrypted, { companyId: 'co_1', userId: 'user_alice', provider: 'ANTIGRAVITY' }),
        VaultDecryptionError
    );
});

test('maskAccountLabel masks emails and handles', () => {
    assert.equal(maskAccountLabel('alice@example.com'), 'al***@example.com');
    assert.equal(maskAccountLabel('a@example.com'), 'a***@example.com');
    assert.equal(maskAccountLabel('creatorhandle'), 'cre***');
    assert.equal(maskAccountLabel(null), null);
});
