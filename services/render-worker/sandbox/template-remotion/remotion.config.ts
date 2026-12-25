import { Config } from '@remotion/cli/config';

Config.setBrowserExecutable('/usr/bin/chromium');
Config.setChromiumOpenGlRenderer('swangle');
Config.setVideoImageFormat('jpeg');
Config.setOverwriteOutput(true);
Config.setConcurrency(2);
Config.setCodec('h264');
Config.setPixelFormat('yuv420p');
Config.overrideWebpackConfig((currentConfiguration) => ({
  ...currentConfiguration,
  cache: false,
}));
