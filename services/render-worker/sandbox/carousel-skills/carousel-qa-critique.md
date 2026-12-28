# Carousel Skill 04 — Visual & DOM QA Verification

Run `/usr/local/bin/render-carousel-deck` to capture both pixel renders and DOM geometry telemetry on every generated slide.

## Automated Rejection Checks (Fix Immediately if True)
1. **Text Overflow (`overflowX` / `overflowY`)**: `scrollHeight > clientHeight` or `scrollWidth > clientWidth` on slide root or any card container. Fix by tightening copy or stepping down font size `2-6px` until `0` overflow.
2. **Low Contrast (`contrastFailCount > 0`)**: Body text must maintain `>= 4.5:1` WCAG AA luminance ratio against its actual rendered background (`>= 3.0:1` for `>= 36px` bold headings).
3. **Edge Clipping (`edgeClipped`)**: No text element bounding box may intrude closer than `28px` to any canvas edge unless intentionally masked inside a card with padding.
4. **Element Overlap**: Body copy must not collide with portrait cutout bounding boxes (`img` cutout vs `h1/p` bounding boxes checked).
5. **Slide Count Integrity**: Exact number of rendered PNG slides MUST match `requestedSlideCount`, plus multi-page LinkedIn vector `carousel.pdf`.
