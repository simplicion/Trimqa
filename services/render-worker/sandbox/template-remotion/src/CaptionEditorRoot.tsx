import React from 'react';
import { Composition, getInputProps } from 'remotion';
import { CaptionEditorComp, type CaptionEditorCompProps } from './CaptionEditorComp';

export const CaptionEditorRoot: React.FC = () => {
  const rawInput = (getInputProps() || {}) as Partial<CaptionEditorCompProps> & { upscaleQuality?: string };
  const capDurationMs = Math.max(1000, Number(rawInput.durationMs || 15000));
  const capFrames = Math.max(30, Math.round((capDurationMs / 1000) * 30));
  const is2k = rawInput.upscaleQuality === 'uhd_2k';
  const capW = is2k ? 1440 : 1080;
  const capH = is2k ? 2560 : 1920;

  return (
    <Composition
      id="CaptionEditor"
      component={CaptionEditorComp}
      durationInFrames={capFrames}
      fps={30}
      width={capW}
      height={capH}
      defaultProps={{
        baseVideoFile: '',
        durationMs: 15000,
        exportMode: 'video',
        captionTemplateId: 'FOUNDER_PUNCH',
        words: [],
        segments: [],
        textOverlays: [],
        mediaOverlays: [],
        ...(rawInput || {}),
      }}
    />
  );
};
