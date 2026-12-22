/** Run: npx tsx --test packages/domains/social-media/test/publishing/oauth-multipage.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import { getOAuthProvider } from "../../src/publishing/oauth-providers";

test("facebookProvider.authorizeUrl requests rerequest for declined permissions/pages", () => {
  const prevId = process.env.META_APP_ID;
  const prevSecret = process.env.META_APP_SECRET;
  process.env.META_APP_ID = "fb-app-123";
  process.env.META_APP_SECRET = "secret";
  try {
    const facebook = getOAuthProvider("facebook");
    const url = new URL(
      facebook.authorizeUrl({
        state: "state-xyz",
        redirectUri: "https://api.example.com/callback",
      })
    );
    assert.equal(url.searchParams.get("auth_type"), "rerequest");
    assert.equal(url.searchParams.get("client_id"), "fb-app-123");
  } finally {
    if (prevId === undefined) delete process.env.META_APP_ID;
    else process.env.META_APP_ID = prevId;
    if (prevSecret === undefined) delete process.env.META_APP_SECRET;
    else process.env.META_APP_SECRET = prevSecret;
  }
});

test("youtubeProvider allows explicit multi-account selection", () => {
  assert.equal(getOAuthProvider("youtube").selectable, true);
});

test("facebookProvider.discoverAccounts follows paging.next across multiple pages", async () => {
  const originalFetch = globalThis.fetch;
  const requested: string[] = [];
  globalThis.fetch = (async (input: string | URL | Request) => {
    const u = String(input);
    requested.push(u);
    if (u.includes("after=page2cursor")) {
      return new Response(
        JSON.stringify({
          data: [
            { id: "page-2", name: "Second Brand Page", access_token: "tok-2", category: "Business" },
            { id: "page-3", name: "Third Brand Page", access_token: "tok-3", category: "Creator" },
          ],
        }),
        { status: 200, headers: { "content-type": "application/json" } }
      );
    }
    return new Response(
      JSON.stringify({
        data: [{ id: "page-1", name: "First Brand Page", access_token: "tok-1", category: "Media" }],
        paging: { next: "https://graph.facebook.com/v21.0/me/accounts?after=page2cursor" },
      }),
      { status: 200, headers: { "content-type": "application/json" } }
    );
  }) as typeof fetch;
  try {
    const accounts = await getOAuthProvider("facebook").discoverAccounts({
      accessToken: "user-tok",
      expiresAt: null,
      scopes: [],
      tokenType: "bearer",
    });
    assert.equal(accounts.length, 3);
    assert.deepEqual(
      accounts.map((a) => a.platformAccountId),
      ["page-1", "page-2", "page-3"]
    );
    assert.equal(requested.length, 2);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
