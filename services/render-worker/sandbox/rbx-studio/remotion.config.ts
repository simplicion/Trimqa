import { Config } from '@remotion/cli/config';

Config.setBrowserExecutable('/usr/bin/chromium');
Config.setChromiumOpenGlRenderer('swangle');
Config.setDelayRenderTimeoutInMilliseconds(120000);
Config.setVideoImageFormat('jpeg');
Config.setOverwriteOutput(true);
Config.setConcurrency(1);
Config.setCodec('h264');
Config.setPixelFormat('yuv420p');
Config.overrideWebpackConfig((currentConfiguration) => ({
  ...currentConfiguration,
  cache: {
    type: 'filesystem',
    cacheDirectory: '/tmp/remotion-rbx-cache',
  },
}));
