# HyperFrames Kinetic SVG Callout Cards

Instant metric counters, Vox explainers, SaaS checkmarks & split-comparison SVG cards via /usr/local/bin/hyperframe-render.

# HyperFrames Kinetic SVG Callout Cards
- Run `/usr/local/bin/hyperframe-render --template <hormozi-counter|vox-explainer|saas-callout|quote-reveal|split-comparison|explainer-card> --title "..." --metric-value "10X" --out-dir /workspace/project/public/cards --start 2.0 --duration 3.5`.
- Use the generated SVG path via `<Img src={staticFile("cards/...")} />` in Remotion OR apply the returned `filterComplexString` inside direct FFmpeg overlay pipelines for fast B-roll / talking-head callout passes.
