import React from 'react';
import { Composition } from 'remotion';
import { MainComposition, MainCompositionProps } from './Composition';

export const RemotionRoot: React.FC = () => {
  return (
    <Composition
      id="Main"
      component={MainComposition}
      durationInFrames={30 * 15}
      fps={30}
      width={1080}
      height={1920}
      defaultProps={{
        title: 'Trimqa 2D Studio',
        subtitle: 'Generated on your isolated cloud workspace',
        accentColor: '#EA580C',
      } satisfies MainCompositionProps}
    />
  );
};
