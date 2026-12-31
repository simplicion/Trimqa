---
slug: hyperframes-callout-cards
name: HyperFrames Kinetic SVG Callout Cards
category: 2d_animation
isBase: false
tags: hyperframes, callout, svg, hormozi, vox, cards
---

# HyperFrames Kinetic SVG Callout Cards
- Run `/usr/local/bin/hyperframe-render --template <hormozi-counter|vox-explainer|saas-callout|quote-reveal|split-comparison|explainer-card> --title "..." --metric-value "10X" --out-dir /workspace/project/public/cards --start 2.0 --duration 3.5`.
- Renders BOTH `<id>.svg` (for Remotion `<Img src={staticFile("cards/...")} />`) AND transparent `<id>.png` (`pngPath` wired automatically into `filterComplexString` so direct FFmpeg `-filter_complex` overlays work reliably without `--enable-librsvg`).
- Or import the live deterministic React Remotion components directly from `./lib/HyperFrameCards.tsx`: `<HormoziCounterCard />`, `<VoxExplainerCard />`, `<SaasCalloutCard />`, `<QuoteRevealCard />`, `<SplitComparisonCard />`, `<MinimalLowerThirdCard />`, plus `<BeatZoomEffect beatTimestampsSec={[...]} />`.
