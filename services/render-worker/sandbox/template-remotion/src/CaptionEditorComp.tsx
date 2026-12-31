import React from 'react';
import {
  AbsoluteFill,
  Img,
  OffthreadVideo,
  Sequence,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from 'remotion';
import {
  CaptionOverlay,
  type CaptionOverlayOverrides,
  type CaptionSegmentItem,
  type CaptionWordItem,
} from './lib/CaptionOverlay';

export interface CaptionEditorTextItem {
  id: string;
  text: string;
  startMs: number;
  endMs: number;
  expandToFullVideo?: boolean;
  fontFamily?: string;
  fontSize?: number;
  fontSizePx?: number;
  fontWeight?: number;
  color?: string;
  textColor?: string;
  bgColor?: string | null;
  backgroundColor?: string | null;
  strokeColor?: string;
  strokeWidthPx?: number;
  uppercase?: boolean;
  x?: number;
  y?: number;
  positionX?: number;
  positionY?: number;
}

export interface CaptionEditorOverlayItem {
  id: string;
  publicFile: string;
  kind?: 'video' | 'image';
  mediaType?: 'video' | 'image';
  startMs: number;
  endMs: number;
  layout:
    | 'pip'
    | 'cutaway'
    | 'fullscreen'
    | 'split_top_bottom'
    | 'splitTopBottom'
    | 'split_left_right'
    | 'splitLeftRight';
  x?: number;
  y?: number;
  scale?: number;
  opacity?: number;
  shape?: 'rect' | 'rounded' | 'circle';
  chromaKey?: boolean;
}

export interface CaptionEditorCompProps {
  baseVideoFile?: string; // e.g. 'caption_base.mp4' inside public/
  durationMs?: number;
  cropMode?: 'fill' | 'fit' | 'focus';
  exportMode?: 'video' | 'green_screen' | 'blue_screen';
  captionTemplateId?: string;
  captionOverrides?: CaptionOverlayOverrides;
  words?: CaptionWordItem[];
  segments?: CaptionSegmentItem[];
  secondarySegments?: CaptionSegmentItem[];
  faceBoxes?: Array<{ tMs?: number; x: number; y: number; w: number; h: number }>;
  textOverlays?: CaptionEditorTextItem[];
  mediaOverlays?: CaptionEditorOverlayItem[];
}

export const CaptionEditorComp: React.FC<CaptionEditorCompProps> = ({
  baseVideoFile,
  cropMode = 'fit',
  exportMode = 'video',
  captionTemplateId = 'FOUNDER_PUNCH',
  captionOverrides,
  words,
  segments,
  secondarySegments,
  faceBoxes,
  textOverlays = [],
  mediaOverlays = [],
}) => {
  const frame = useCurrentFrame();
  const { fps, width, height } = useVideoConfig();
  const tMs = (frame / fps) * 1000;
  const sf = width / 1080;

  const normLayout = (l: string) => {
    if (l === 'splitTopBottom' || l === 'split_top_bottom') return 'split_top_bottom';
    if (l === 'splitLeftRight' || l === 'split_left_right') return 'split_left_right';
    if (l === 'fullscreen' || l === 'cutaway') return 'cutaway';
    return 'pip';
  };

  const activeSplit = mediaOverlays.find((ov) => {
    const nl = normLayout(ov.layout);
    return tMs >= ov.startMs && tMs <= ov.endMs && (nl === 'split_top_bottom' || nl === 'split_left_right');
  });
  const activeSplitLayout = activeSplit ? normLayout(activeSplit.layout) : null;

  const bgColor =
    exportMode === 'green_screen'
      ? '#00FF00'
      : exportMode === 'blue_screen'
        ? '#0000FF'
        : '#09090B';

  const baseObjectFit = cropMode === 'fit' ? 'contain' : 'cover';

  return (
    <AbsoluteFill style={{ backgroundColor: bgColor }}>
      {/* Offline 40 Google Fonts stylesheet (copied into public/caption-fonts/fonts.css by sandbox runner) */}
      <link rel="stylesheet" href={staticFile('caption-fonts/fonts.css')} />

      {exportMode === 'video' && baseVideoFile ? (
        activeSplit && activeSplitLayout === 'split_top_bottom' ? (
          <>
            <div style={{ position: 'absolute', left: 0, right: 0, top: 0, height: '50%', overflow: 'hidden' }}>
              <Sequence
                from={Math.max(0, Math.round((activeSplit.startMs / 1000) * fps))}
                durationInFrames={Math.max(1, Math.round(((activeSplit.endMs - activeSplit.startMs) / 1000) * fps))}
              >
                <OverlayAssetMedia ov={activeSplit} />
              </Sequence>
            </div>
            <div style={{ position: 'absolute', left: 0, right: 0, bottom: 0, height: '50%', overflow: 'hidden' }}>
              <OffthreadVideo
                src={staticFile(baseVideoFile)}
                style={{ width: '100%', height: '100%', objectFit: 'cover' }}
              />
            </div>
          </>
        ) : activeSplit && activeSplitLayout === 'split_left_right' ? (
          <>
            <div style={{ position: 'absolute', top: 0, bottom: 0, left: 0, width: '50%', overflow: 'hidden' }}>
              <OffthreadVideo
                src={staticFile(baseVideoFile)}
                style={{ width: '100%', height: '100%', objectFit: 'cover' }}
              />
            </div>
            <div style={{ position: 'absolute', top: 0, bottom: 0, right: 0, width: '50%', overflow: 'hidden' }}>
              <Sequence
                from={Math.max(0, Math.round((activeSplit.startMs / 1000) * fps))}
                durationInFrames={Math.max(1, Math.round(((activeSplit.endMs - activeSplit.startMs) / 1000) * fps))}
              >
                <OverlayAssetMedia ov={activeSplit} />
              </Sequence>
            </div>
          </>
        ) : (
          <OffthreadVideo
            src={staticFile(baseVideoFile)}
            style={{ width: '100%', height: '100%', objectFit: baseObjectFit }}
          />
        )
      ) : null}

      {/* Full Cutaway & Floating PiP Media Overlays */}
      {mediaOverlays.map((ov) => {
        const nl = normLayout(ov.layout);
        if (nl === 'split_top_bottom' || nl === 'split_left_right') return null;
        const startFrame = Math.max(0, Math.round((ov.startMs / 1000) * fps));
        const durFrames = Math.max(1, Math.round(((ov.endMs - ov.startMs) / 1000) * fps));
        const opacity = Math.max(0, Math.min(1, ov.opacity ?? 1));
        if (nl === 'cutaway') {
          return (
            <Sequence key={ov.id} from={startFrame} durationInFrames={durFrames}>
              <AbsoluteFill style={{ opacity }}>
                <OverlayAssetMedia ov={ov} />
              </AbsoluteFill>
            </Sequence>
          );
        }
        const scale = Math.max(0.15, Math.min(0.85, ov.scale ?? 0.36));
        const boxW = Math.round(width * scale);
        const boxH = ov.shape === 'circle' ? boxW : Math.round(boxW * 1.15);
        const cx = (ov.x ?? 0.74) * width;
        const cy = (ov.y ?? 0.18) * height;
        const radius = ov.shape === 'circle' ? 9999 : ov.shape === 'rounded' ? Math.round(22 * sf) : 0;
        return (
          <Sequence key={ov.id} from={startFrame} durationInFrames={durFrames}>
            <div
              style={{
                position: 'absolute',
                left: `${Math.round(cx - boxW / 2)}px`,
                top: `${Math.round(cy - boxH / 2)}px`,
                width: `${boxW}px`,
                height: `${boxH}px`,
                borderRadius: `${radius}px`,
                overflow: 'hidden',
                opacity,
                border: '2px solid rgba(255,255,255,0.28)',
              }}
            >
              <OverlayAssetMedia ov={ov} />
            </div>
          </Sequence>
        );
      })}

      {/* Text Overlays (including "Expand to Entire Video" spans) */}
      {textOverlays.map((txt) => {
        if (!txt.expandToFullVideo && (tMs < txt.startMs || tMs > txt.endMs)) return null;
        const x = txt.x ?? txt.positionX ?? 0.5;
        const y = txt.y ?? txt.positionY ?? 0.24;
        const fSize = (txt.fontSize ?? txt.fontSizePx ?? 64) * sf;
        const strokeW = (txt.strokeWidthPx ?? 0) * sf;
        const fillHex = txt.color || txt.textColor || '#FFFFFF';
        const pillHex = txt.bgColor ?? txt.backgroundColor ?? undefined;
        const content = txt.uppercase ? txt.text.toUpperCase() : txt.text;
        return (
          <div
            key={txt.id}
            style={{
              position: 'absolute',
              left: `${x * 100}%`,
              top: `${y * 100}%`,
              transform: 'translate(-50%, -50%)',
              maxWidth: '88%',
              textAlign: 'center',
              fontFamily: `'${txt.fontFamily || 'Inter'}', 'Noto Sans Devanagari', 'Noto Sans', sans-serif`,
              fontSize: `${fSize}px`,
              fontWeight: txt.fontWeight ?? 800,
              color: fillHex,
              lineHeight: 1.18,
              backgroundColor: pillHex,
              padding: pillHex ? `${Math.round(10 * sf)}px ${Math.round(20 * sf)}px` : undefined,
              borderRadius: pillHex ? `${Math.round(14 * sf)}px` : undefined,
              WebkitTextStroke: strokeW > 0 ? `${Math.max(1, strokeW)}px ${txt.strokeColor || '#000000'}` : undefined,
              paintOrder: 'stroke fill',
              textShadow: '0 3px 10px rgba(0,0,0,0.45)',
            }}
          >
            {content}
          </div>
        );
      })}

      {/* 52-Template Caption V2 Layer */}
      <CaptionOverlay
        words={words}
        segments={segments}
        secondarySegments={secondarySegments}
        templateId={captionTemplateId}
        overrides={captionOverrides}
        faceBoxes={faceBoxes}
      />
    </AbsoluteFill>
  );
};

const OverlayAssetMedia: React.FC<{ ov: CaptionEditorOverlayItem }> = ({ ov }) => {
  const mediaKind =
    ov.kind ||
    ov.mediaType ||
    (/\.(mp4|mov|webm|mkv|m4v)(\?|$)/i.test(ov.publicFile) ? 'video' : 'image');
  if (mediaKind === 'video') {
    return (
      <OffthreadVideo
        src={staticFile(ov.publicFile)}
        style={{ width: '100%', height: '100%', objectFit: 'cover' }}
        muted
      />
    );
  }
  return (
    <Img
      src={staticFile(ov.publicFile)}
      style={{ width: '100%', height: '100%', objectFit: 'cover' }}
    />
  );
};
