---
slug: ffmpeg-visual-fx
name: FFmpeg & Remotion Visual FX, Beat Zoom & Censor Recipes
category: visuals_seo
isBase: false
tags: ffmpeg, vfx, glitch, grain, vignette, speed-ramp, beat-zoom, censor-blur
---

# FFmpeg & Remotion Visual FX Recipes (Migrated from Pro Video FX Engine)
- **Audio Beat-Pulse Zoom (`BeatZoomEffect`)**: Import `<BeatZoomEffect beatTimestampsSec={peaks} />` from `/workspace/project/src/lib/HyperFrameCards.tsx` to punch scale (`1.0 -> 1.055`) over vocal/music peaks deterministically using `useCurrentFrame()`.
- **Region Censor / Privacy Blur (`delogo` / `boxblur`)**: Mask sensitive text/faces on `B-roll` with `-filter_complex "[0:v]crop=W:H:X:Y,boxblur=16[b];[0:v][b]overlay=X:Y"`.
- **Cinematography FX Filter Library**:
  - Film grain: `-vf "noise=alls=8:allf=t+u"`
  - Warm vignette + halation: `-vf "vignette=angle=PI/3.2,eq=contrast=1.06"`
  - Chromatic VHS glitch pulse: `-vf "rgbashift=rh=-3:bh=3:enable='between(t,2.0,2.25)'"`
  - Handheld camera micro-shake: `-vf "crop=iw*0.95:ih*0.95:(iw*0.025)+sin(t*18)*4:(ih*0.025)+cos(t*14)*4,scale=1080:1920"`
  - Speed ramp highlight: `-vf "setpts='if(between(T,1.0,2.5),0.5*PTS,PTS)'"`
