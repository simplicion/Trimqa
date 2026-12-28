# Carousel Skill 04 — Visual & DOM QA Verification

Run `/usr/local/bin/render-carousel-deck` to capture both pixel renders and DOM geometry telemetry on every generated slide.

## Automated Rejection Checks (Fix Immediately if True)
1. **Text Overflow (`overflowX` / `overflowY`)**: `scrollHeight > clientHeight` or `scrollWidth > clientWidth` on slide root or any card container. Fix by tightening copy or stepping down font size `2-6px` until `0` overflow.
2. **Low Contrast (`contrastFailCount > 0`)**: Body text must maintain `>= 4.5:1` WCAG AA luminance ratio against its actual rendered background (`>= 3.0:1` for `>= 36px` bold headings).
3. **Edge Clipping (`edgeClipped`)**: No text element bounding box may intrude closer than `28px` to any canvas edge unless intentionally masked inside a card with padding.
4. **Element Overlap (`cutoutOverlapCount === 0`)**: Body copy and primary headlines must NOT collide with portrait cutout bounding boxes (`class="cutout"`).
5. **Image Integrity (`brokenImageCount === 0`)**: Every `<img>` tag must decode with `naturalWidth > 0`. Never reference missing or un-downloaded filenames.
6. **Slide Count & Reference Fidelity**: Exact number of rendered PNG slides MUST match `requestedSlideCount`, plus multi-page LinkedIn vector `carousel.pdf`. When `ref-01..ref-05` screenshots exist in `/workspace/references/`, inspect rendered `slide-01..NN.png` against those reference screenshots for color palette, card radius, badge geometry, and visual density — refine HTML/CSS immediately if mismatched.
