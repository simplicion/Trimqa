import React from 'react';
import { interpolate, spring, useCurrentFrame, useVideoConfig } from 'remotion';

/**
 * Shortcraft High-Retention Components:
 * Mobile-safe hooks, circular 3-2-1 countdown rings, and strike-through value reframes.
 */
export const SlidePillHeader: React.FC<{
  stepLabel: string;
  accentColor?: string;
}> = ({ stepLabel, accentColor = '#EA580C' }) => {
  return (
    <div
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 8,
        padding: '8px 18px',
        borderRadius: 999,
        backgroundColor: 'rgba(234, 88, 12, 0.12)',
        border: `1.5px solid ${accentColor}`,
        color: accentColor,
        fontSize: 22,
        fontWeight: 800,
        letterSpacing: 0.8,
      }}
    >
      {stepLabel}
    </div>
  );
};

export const CountdownRing: React.FC<{
  secondsTotal?: number;
  startFrame?: number;
  size?: number;
  accentColor?: string;
}> = ({
  secondsTotal = 3,
  startFrame = 0,
  size = 110,
  accentColor = '#EA580C',
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const elapsed = Math.max(0, (frame - startFrame) / (fps > 0 ? fps : 30));
  const remaining = Math.max(0, Math.ceil(secondsTotal - elapsed));
  const progress = Math.min(1, elapsed / Math.max(0.5, secondsTotal));
  const stroke = 9;
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  const dashOffset = c * progress;

  return (
    <div
      style={{
        position: 'relative',
        width: size,
        height: size,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      <svg width={size} height={size}>
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          stroke="#E4E4E7"
          strokeWidth={stroke}
          fill="none"
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          stroke={accentColor}
          strokeWidth={stroke}
          strokeDasharray={c}
          strokeDashoffset={dashOffset}
          strokeLinecap="round"
          transform={`rotate(-90 ${size / 2} ${size / 2})`}
          fill="none"
        />
      </svg>
      <span
        style={{
          position: 'absolute',
          fontSize: 38,
          fontWeight: 900,
          color: '#18181B',
        }}
      >
        {remaining}
      </span>
    </div>
  );
};

export const StrikeReframeCard: React.FC<{
  oldWay: string;
  newWay: string;
  startFrame?: number;
}> = ({ oldWay, newWay, startFrame = 0 }) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const local = Math.max(0, frame - startFrame);
  const strikeProgress = interpolate(local, [4, 16], [0, 100], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });
  const reveal = spring({
    frame: Math.max(0, local - 14),
    fps,
    config: { damping: 14, stiffness: 180 },
  });

  return (
    <div
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: 18,
        padding: 28,
        borderRadius: 24,
        backgroundColor: '#FFFFFF',
        border: '1.5px solid #E4E4E7',
        width: '100%',
      }}
    >
      <div style={{ position: 'relative', alignSelf: 'flex-start' }}>
        <span style={{ fontSize: 34, fontWeight: 700, color: '#71717A' }}>
          {oldWay}
        </span>
        <div
          style={{
            position: 'absolute',
            left: 0,
            top: '50%',
            height: 4,
            width: `${strikeProgress}%`,
            backgroundColor: '#EF4444',
          }}
        />
      </div>
      <div
        style={{
          opacity: reveal,
          transform: `translate3d(0, ${interpolate(reveal, [0, 1], [16, 0])}px, 0)`,
          padding: '14px 18px',
          borderRadius: 14,
          backgroundColor: '#ECFDF5',
          border: '1.5px solid #10B981',
          color: '#065F46',
          fontSize: 36,
          fontWeight: 800,
        }}
      >
        {newWay}
      </div>
    </div>
  );
};
