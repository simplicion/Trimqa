import React from 'react';
import { interpolate, spring, useCurrentFrame, useVideoConfig } from 'remotion';

export interface HyperFrameCardProps {
  title: string;
  subtitle?: string;
  metricValue?: string;
  metricLabel?: string;
  tag?: string;
  accentColor?: string;
  leftLabel?: string;
  rightLabel?: string;
}

/** Smooth spring-animated Hormozi/Explainer metric counter card. */
export const HormoziCounterCard: React.FC<HyperFrameCardProps> = ({
  title,
  metricValue = '10X',
  metricLabel = 'Performance Gain',
  tag = 'INSIGHT',
  accentColor = '#FACC15',
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const pop = spring({ frame, fps, config: { damping: 14, stiffness: 170 } });
  const scale = interpolate(pop, [0, 1], [0.88, 1.0]);
  return (
    <div
      style={{
        width: 760,
        padding: '28px 34px',
        borderRadius: 26,
        backgroundColor: 'rgba(9, 13, 22, 0.94)',
        border: `3px solid ${accentColor}`,
        boxShadow: '0 18px 40px rgba(0,0,0,0.55)',
        transform: `scale(${scale})`,
        transformOrigin: 'center center',
        fontFamily: 'Montserrat, Inter, sans-serif',
      }}
    >
      <div
        style={{
          display: 'inline-block',
          padding: '6px 14px',
          borderRadius: 99,
          backgroundColor: `${accentColor}33`,
          color: accentColor,
          fontSize: 15,
          fontWeight: 900,
          letterSpacing: '0.1em',
          marginBottom: 12,
        }}
      >
        {tag.toUpperCase()}
      </div>
      <div style={{ fontSize: 82, fontWeight: 900, color: accentColor, lineHeight: 1.0, letterSpacing: '-0.04em' }}>
        {metricValue}
      </div>
      <div style={{ marginTop: 12, fontSize: 28, fontWeight: 800, color: '#FFFFFF' }}>{title}</div>
      <div style={{ marginTop: 4, fontSize: 18, fontWeight: 600, color: '#94A3B8' }}>{metricLabel}</div>
    </div>
  );
};

/** Vox-style documentary editorial card with left accent bar & wipe reveal. */
export const VoxExplainerCard: React.FC<HyperFrameCardProps> = ({
  title,
  subtitle = '',
  tag = 'EXPLAINER',
  accentColor = '#3B82F6',
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const slide = spring({ frame, fps, config: { damping: 16, stiffness: 150 } });
  const tx = interpolate(slide, [0, 1], [-24, 0]);
  return (
    <div
      style={{
        width: 860,
        padding: '26px 32px',
        borderRadius: 22,
        backgroundColor: 'rgba(11, 15, 23, 0.95)',
        border: `2px solid ${accentColor}`,
        borderLeft: `12px solid ${accentColor}`,
        boxShadow: '0 20px 44px rgba(0,0,0,0.65)',
        transform: `translateX(${tx}px)`,
        fontFamily: 'Inter, sans-serif',
      }}
    >
      <div
        style={{
          display: 'inline-block',
          padding: '5px 12px',
          borderRadius: 6,
          backgroundColor: `${accentColor}38`,
          color: accentColor,
          fontSize: 14,
          fontWeight: 800,
          letterSpacing: '0.08em',
          marginBottom: 10,
        }}
      >
        {tag.toUpperCase()}
      </div>
      <div style={{ fontSize: 34, fontWeight: 800, color: '#F8FAFC', lineHeight: 1.15 }}>{title}</div>
      {subtitle ? <div style={{ marginTop: 8, fontSize: 20, fontWeight: 500, color: '#94A3B8' }}>{subtitle}</div> : null}
    </div>
  );
};

/** Clean SaaS feature verification pill card. */
export const SaasCalloutCard: React.FC<HyperFrameCardProps> = ({
  title,
  subtitle = 'Verified Workflow',
  accentColor = '#22C55E',
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const pop = spring({ frame, fps, config: { damping: 15, stiffness: 160 } });
  return (
    <div
      style={{
        width: 700,
        padding: '20px 26px',
        borderRadius: 20,
        backgroundColor: 'rgba(15, 23, 42, 0.94)',
        border: `2px solid ${accentColor}`,
        display: 'flex',
        alignItems: 'center',
        gap: 18,
        transform: `scale(${interpolate(pop, [0, 1], [0.92, 1])})`,
        fontFamily: 'Inter, sans-serif',
      }}
    >
      <div
        style={{
          width: 44,
          height: 44,
          borderRadius: 22,
          backgroundColor: `${accentColor}33`,
          color: accentColor,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          fontSize: 24,
          fontWeight: 900,
        }}
      >
        ✓
      </div>
      <div>
        <div style={{ fontSize: 25, fontWeight: 800, color: '#FFFFFF' }}>{title}</div>
        <div style={{ marginTop: 2, fontSize: 16, fontWeight: 500, color: '#94A3B8' }}>{subtitle}</div>
      </div>
    </div>
  );
};

/** Quote highlight callout with editorial serif accent. */
export const QuoteRevealCard: React.FC<HyperFrameCardProps> = ({
  title,
  subtitle = '',
  accentColor = '#EA580C',
}) => (
  <div
    style={{
      width: 820,
      padding: '28px 34px',
      borderRadius: 22,
      backgroundColor: 'rgba(9, 9, 11, 0.92)',
      border: '1px solid rgba(255,255,255,0.16)',
      borderTop: `4px solid ${accentColor}`,
      fontFamily: 'Playfair Display, Georgia, serif',
    }}
  >
    <div style={{ fontSize: 32, fontWeight: 700, color: '#FFFFFF', lineHeight: 1.28 }}>"{title}"</div>
    {subtitle ? (
      <div style={{ marginTop: 10, fontSize: 16, fontWeight: 600, color: accentColor, fontFamily: 'Inter, sans-serif' }}>
        — {subtitle}
      </div>
    ) : null}
  </div>
);

/** Before vs After / Old vs New comparison banner. */
export const SplitComparisonCard: React.FC<HyperFrameCardProps> = ({
  title,
  leftLabel = 'Before',
  rightLabel = 'After',
  accentColor = '#38BDF8',
}) => (
  <div
    style={{
      width: 820,
      padding: '18px 24px',
      borderRadius: 18,
      backgroundColor: 'rgba(15, 23, 42, 0.94)',
      border: `2px solid ${accentColor}`,
      fontFamily: 'Inter, sans-serif',
    }}
  >
    <div style={{ fontSize: 15, fontWeight: 700, color: '#94A3B8', textAlign: 'center', marginBottom: 10 }}>
      {title}
    </div>
    <div style={{ display: 'flex', gap: 14 }}>
      <div style={{ flex: 1, padding: '12px 16px', borderRadius: 12, backgroundColor: 'rgba(239,68,68,0.18)', color: '#FCA5A5', fontWeight: 700, textAlign: 'center' }}>
        {leftLabel}
      </div>
      <div style={{ flex: 1, padding: '12px 16px', borderRadius: 12, backgroundColor: 'rgba(34,197,94,0.2)', color: '#86EFAC', fontWeight: 700, textAlign: 'center' }}>
        {rightLabel}
      </div>
    </div>
  </div>
);

/** Minimal speaker lower-third pill. */
export const MinimalLowerThirdCard: React.FC<HyperFrameCardProps> = ({
  title,
  subtitle = '',
  accentColor = '#F59E0B',
}) => (
  <div
    style={{
      display: 'inline-flex',
      flexDirection: 'column',
      padding: '12px 20px',
      borderRadius: 14,
      backgroundColor: 'rgba(9, 9, 11, 0.88)',
      borderLeft: `5px solid ${accentColor}`,
      fontFamily: 'Inter, sans-serif',
    }}
  >
    <div style={{ fontSize: 22, fontWeight: 800, color: '#FFFFFF' }}>{title}</div>
    {subtitle ? <div style={{ fontSize: 14, fontWeight: 600, color: accentColor }}>{subtitle}</div> : null}
  </div>
);

/** Deterministic audio-beat / vocal-stress zoom pulse wrapper using useCurrentFrame(). */
export const BeatZoomEffect: React.FC<{
  beatTimestampsSec?: number[];
  pulseScale?: number;
  decayFrames?: number;
  children: React.ReactNode;
}> = ({ beatTimestampsSec = [], pulseScale = 1.055, decayFrames = 8, children }) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  let boost = 0;
  for (const t of beatTimestampsSec) {
    const startF = Math.round(t * fps);
    if (frame >= startF && frame < startF + decayFrames) {
      const local = interpolate(frame - startF, [0, decayFrames], [1, 0], { extrapolateRight: 'clamp' });
      if (local > boost) boost = local;
    }
  }
  const scale = 1.0 + boost * Math.max(0, pulseScale - 1.0);
  return (
    <div style={{ width: '100%', height: '100%', transform: `scale(${scale.toFixed(4)})`, transformOrigin: 'center center' }}>
      {children}
    </div>
  );
};
