import React from 'react';
import { AbsoluteFill, interpolate, spring, useCurrentFrame, useVideoConfig } from 'remotion';

export type MainCompositionProps = {
  title: string;
  subtitle: string;
  accentColor: string;
};

export const MainComposition: React.FC<MainCompositionProps> = ({
  title,
  subtitle,
  accentColor,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();

  const titleSpring = spring({ frame, fps, config: { damping: 14, stiffness: 120 } });
  const subtitleOpacity = interpolate(frame, [0, 24], [0.92, 1], { extrapolateRight: 'clamp' });
  const barWidth = interpolate(frame, [0, 36], [140, 260], { extrapolateRight: 'clamp' });

  return (
    <AbsoluteFill
      style={{
        backgroundColor: '#FFFFFF',
        color: '#18181B',
        justifyContent: 'center',
        alignItems: 'center',
        padding: 80,
        fontFamily: 'Inter, Noto Sans, sans-serif',
      }}
    >
      <div
        style={{
          transform: `translateY(${(1 - titleSpring) * 16}px) scale(${0.97 + titleSpring * 0.03})`,
          opacity: 0.94 + titleSpring * 0.06,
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
            color: '#52525B',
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
