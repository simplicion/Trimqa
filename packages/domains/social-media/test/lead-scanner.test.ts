/** Run: npx tsx --test packages/domains/social-media/test/lead-scanner.test.ts */
import test, { afterEach } from "node:test";
import assert from "node:assert/strict";
import {
  extractContactAndIntent,
  buildPlatformProfileUrl,
  encodeLeadNotes,
  decodeLeadNotes,
  LeadScannerService,
} from "../src/engagement/lead-scanner.service";
import { setPublishingDb } from "../src/publishing/http";

afterEach(() => setPublishingDb(null));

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

test("extractContactAndIntent recognizes consultation and details requests in comments", () => {
  const consult = extractContactAndIntent("Want to book a consultation, details please");
  assert.equal(consult.isLead, true);
  assert.ok(consult.intentMatched.includes("consultation") || consult.intentMatched.includes("details please"));
});

test("LeadScannerService.captureCommentLeadIfSignal stores live comment leads and preserves converted status", async () => {
  const rows: any[] = [];
  const fakeDb: any = {
    lead: {
      findFirst: async ({ where }: any) => {
        return rows.find((r) => {
          if (r.userId !== where.userId || r.source !== where.source || (r.deletedAt ?? null) !== null) return false;
          if (where.projectId && r.projectId !== where.projectId) return false;
          const ors = where.OR || [];
          return ors.some((c: any) => {
            if (c.email && r.email === c.email) return true;
            if (c.notes?.contains && String(r.notes || "").includes(c.notes.contains)) return true;
            if (c.name && r.name === c.name && (!c.notes?.contains || String(r.notes || "").includes(c.notes.contains))) return true;
            return false;
          });
        }) ?? null;
      },
      create: async ({ data }: any) => {
        const created = { id: `lead_${rows.length + 1}`, ...data };
        rows.push(created);
        return created;
      },
      update: async ({ where, data }: any) => {
        const idx = rows.findIndex((r) => r.id === where.id);
        if (idx >= 0) rows[idx] = { ...rows[idx], ...data };
        return rows[idx];
      },
    },
  };
  setPublishingDb(fakeDb);

  // Casual praise comment is skipped
  const casual = await LeadScannerService.captureCommentLeadIfSignal({
    userId: "u1",
    projectId: "p1",
    platform: "instagram",
    commentId: "c0",
    authorHandle: "viewer1",
    text: "Great video!",
  });
  assert.equal(casual, "skipped");
  assert.equal(rows.length, 0);

  // Own brand comment is skipped even if keyword appears
  const selfComment = await LeadScannerService.captureCommentLeadIfSignal({
    userId: "u1",
    projectId: "p1",
    platform: "instagram",
    commentId: "c_self",
    authorHandle: "@brandowner",
    text: "Check pricing link",
    ownUsernames: ["brandowner"],
  });
  assert.equal(selfComment, "skipped");
  assert.equal(rows.length, 0);

  // Buying-intent comment creates a social_comment lead
  const created = await LeadScannerService.captureCommentLeadIfSignal({
    userId: "u1",
    projectId: "p1",
    platform: "instagram",
    commentId: "c1",
    authorHandle: "dr_buyer",
    authorName: "Dr Buyer",
    postId: "post1",
    postTitle: "Clinic Growth Reel",
    text: "Interested! Send details to buyer@clinic.com",
  });
  assert.equal(created, "created");
  assert.equal(rows.length, 1);
  assert.equal(rows[0].source, "social_comment:instagram");
  assert.equal(rows[0].email, "buyer@clinic.com");
  assert.equal(rows[0].projectId, "p1");
  assert.equal(decodeLeadNotes(rows[0].notes).meta?.sourceCommentId, "c1");

  // Converted lead must not be downgraded or duplicated
  rows[0].status = "converted";
  const afterConverted = await LeadScannerService.captureCommentLeadIfSignal({
    userId: "u1",
    projectId: "p1",
    platform: "instagram",
    commentId: "c1",
    authorHandle: "dr_buyer",
    authorName: "Dr Buyer",
    text: "Interested! Send details to buyer@clinic.com",
  });
  assert.equal(afterConverted, "skipped");
  assert.equal(rows[0].status, "converted");
});
