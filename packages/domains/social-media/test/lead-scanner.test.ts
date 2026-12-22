/** Run: npx tsx --test packages/domains/social-media/test/lead-scanner.test.ts */
import test from "node:test";
import assert from "node:assert/strict";
import {
  extractContactAndIntent,
  buildPlatformProfileUrl,
  encodeLeadNotes,
  decodeLeadNotes,
} from "../src/engagement/lead-scanner.service";

test("extractContactAndIntent detects email, phone, and buying intent accurately", () => {
  const withEmail = extractContactAndIntent("Interested! Please send pricing to founder@acme.io");
  assert.equal(withEmail.isLead, true);
  assert.equal(withEmail.email, "founder@acme.io");
  assert.ok(withEmail.intentMatched.length > 0);
  assert.ok(withEmail.score >= 50);

  const withPhone = extractContactAndIntent("Call me on +91 98765 43210 for a demo");
  assert.equal(withPhone.isLead, true);
  assert.ok(withPhone.phone && withPhone.phone.includes("98765"), withPhone.phone ?? "");

  const intentOnly = extractContactAndIntent("How much does your monthly package cost? Please DM me");
  assert.equal(intentOnly.isLead, true);
  assert.equal(intentOnly.email, null);
  assert.ok(intentOnly.intentMatched.includes("how much") || intentOnly.intentMatched.includes("cost"));

  const casual = extractContactAndIntent("Awesome video bro!");
  assert.equal(casual.isLead, false);
  assert.equal(casual.email, null);
  assert.equal(casual.phone, null);
  assert.equal(casual.score, 0);
});

test("buildPlatformProfileUrl builds direct profile URLs per platform", () => {
  assert.equal(buildPlatformProfileUrl("instagram", "@riya.studio"), "https://www.instagram.com/riya.studio/");
  assert.equal(buildPlatformProfileUrl("instagram", "riya.studio"), "https://www.instagram.com/riya.studio/");
  assert.equal(buildPlatformProfileUrl("youtube", "@riyachannel"), "https://www.youtube.com/@riyachannel");
  assert.equal(buildPlatformProfileUrl("youtube", "UC123456789012345678"), "https://www.youtube.com/channel/UC123456789012345678");
  assert.equal(buildPlatformProfileUrl("linkedin", "riya-sharma"), "https://www.linkedin.com/in/riya-sharma");
  assert.equal(buildPlatformProfileUrl("facebook", "1029384756"), "https://www.facebook.com/1029384756");
});

test("encodeLeadNotes and decodeLeadNotes preserve structured source metadata", () => {
  const encoded = encodeLeadNotes({
    projectId: "proj_1",
    platform: "instagram",
    handle: "alex",
    sourceKind: "comment",
    sourcePostTitle: "Growth Reel",
    profileUrl: "https://www.instagram.com/alex/",
    snippet: "Price please?",
    summary: "Interested in coaching",
  });
  const decoded = decodeLeadNotes(encoded);
  assert.equal(decoded.plainNotes, "Interested in coaching");
  assert.equal(decoded.meta?.sourceKind, "comment");
  assert.equal(decoded.meta?.sourcePostTitle, "Growth Reel");
  assert.equal(decoded.meta?.profileUrl, "https://www.instagram.com/alex/");
  assert.equal(decoded.meta?.snippet, "Price please?");
});
