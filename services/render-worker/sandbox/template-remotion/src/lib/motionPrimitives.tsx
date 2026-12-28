import React from 'react';
import { interpolate, spring, useCurrentFrame, useVideoConfig } from 'remotion';

/**
 * Motionmaxxing Deterministic Camera & Choreography Kit.
 * Zero CSS filter/backdrop blurs — pure GPU-friendly transform & opacity compositing.
 */
export const MotionCameraRig: React.FC<{
  children: React.ReactNode;
  punchStartFrame?: number;
  baseScale?: number;
  punchScale?: number;
  panX?: number;
  panY?: number;
}> = ({
  children,
  punchStartFrame = 0,
  baseScale = 1,
  punchScale = 1.045,
  panX = 0,
  panY = 0,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const localFrame = Math.max(0, frame - punchStartFrame);
  const progress = spring({
    frame: localFrame,
    fps,
    config: { damping: 16, stiffness: 160, mass: 0.85 },
  });
  const scale = interpolate(progress, [0, 1], [baseScale, punchScale]);
  const tx = interpolate(progress, [0, 1], [0, panX]);
  const ty = interpolate(progress, [0, 1], [0, panY]);

  return (
    <div
      style={{
        width: '100%',
        height: '100%',
        transform: `translate3d(${tx}px, ${ty}px, 0) scale(${scale})`,
        transformOrigin: 'center center',
      }}
    >
      {children}
    </div>
  );
};

export const SpringReveal: React.FC<{
  children: React.ReactNode;
  delayFrames?: number;
  offsetY?: number;
  offsetX?: number;
  initialScale?: number;
  style?: React.CSSProperties;
}> = ({
  children,
  delayFrames = 0,
  offsetY = 36,
  offsetX = 0,
  initialScale = 0.94,
  style,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const localFrame = Math.max(0, frame - delayFrames);
  const s = spring({
    frame: localFrame,
    fps,
    config: { damping: 13, stiffness: 190, mass: 0.78 },
  });
  const y = interpolate(s, [0, 1], [offsetY, 0]);
  const x = interpolate(s, [0, 1], [offsetX, 0]);
  const scale = interpolate(s, [0, 1], [initialScale, 1]);
  const opacity = interpolate(localFrame, [0, 6], [0, 1], {
    extrapolateRight: 'clamp',
  });

  return (
    <div
      style={{
        ...style,
        opacity,
        transform: `translate3d(${x}px, ${y}px, 0) scale(${scale})`,
      }}
    >
      {children}
    </div>
  );
};

export const RubberStampSlam: React.FC<{
  label: string;
  startFrame?: number;
  accentColor?: string;
  rotateDeg?: number;
}> = ({
  label,
  startFrame = 0,
  accentColor = '#EA580C',
  rotateDeg = -7,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  const local = Math.max(0, frame - startFrame);
  const s = spring({
    frame: local,
    fps,
    config: { damping: 11, stiffness: 240, mass: 0.65 },
  });
  const scale = interpolate(s, [0, 1], [2.1, 1]);
  const opacity = interpolate(local, [0, 4], [0, 1], {
    extrapolateRight: 'clamp',
  });

  return (
    <div
      style={{
        display: 'inline-block',
        padding: '10px 22px',
        borderRadius: 12,
        border: `4px solid ${accentColor}`,
        backgroundColor: 'rgba(255, 255, 255, 0.96)',
        color: accentColor,
        fontSize: 28,
        fontWeight: 900,
        letterSpacing: 1.5,
        opacity,
        transform: `rotate(${rotateDeg}deg) scale(${scale})`,
      }}
    >
      {label}
    </div>
  );
};
