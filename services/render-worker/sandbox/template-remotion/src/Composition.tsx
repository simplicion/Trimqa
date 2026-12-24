import React from 'react';
import { AbsoluteFill, interpolate, spring, useCurrentFrame, useVideoConfig } from 'remotion';

export interface MainCompositionProps {
  title: string;
  subtitle: string;
  accentColor: string;
}

export const MainComposition: React.FC<MainCompositionProps> = ({
  title,
  subtitle,
  accentColor,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();

  const titleSpring = spring({ frame, fps, config: { damping: 14, stiffness: 120 } });
  const subtitleOpacity = interpolate(frame, [18, 38], [0, 1], { extrapolateRight: 'clamp' });
  const barWidth = interpolate(frame, [8, 45], [0, 260], { extrapolateRight: 'clamp' });

  return (
    <AbsoluteFill
      style={{
        backgroundColor: '#020617',
        color: '#F8FAFC',
        justifyContent: 'center',
        alignItems: 'center',
        padding: 80,
        fontFamily: 'Inter, Noto Sans, sans-serif',
      }}
    >
      <div
        style={{
          transform: `translateY(${(1 - titleSpring) * 40}px) scale(${0.92 + titleSpring * 0.08})`,
          opacity: titleSpring,
          textAlign: 'center',
        }}
      >
        <div style={{ fontSize: 78, fontWeight: 800, letterSpacing: -2, lineHeight: 1.08 }}>
          {title}
        </div>
        <div
          style={{
            height: 8,
            width: barWidth,
            backgroundColor: accentColor,
            borderRadius: 999,
            margin: '32px auto',
          }}
        />
        <div
          style={{
            fontSize: 36,
            fontWeight: 500,
            color: '#94A3B8',
            opacity: subtitleOpacity,
            maxWidth: 820,
            lineHeight: 1.35,
          }}
        >
          {subtitle}
        </div>
      </div>
    </AbsoluteFill>
  );
};
