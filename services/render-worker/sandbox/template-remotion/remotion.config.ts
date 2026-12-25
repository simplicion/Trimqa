import fs from 'fs';
import path from 'path';
import { Config } from '@remotion/cli/config';

function projectUsesWebGL(srcDir: string): boolean {
  const stack = [srcDir];
  const webglRe = /from\s+['"](?:three|@react-three\/|@remotion\/three)|createStudioStage|threeStage|THREE\.WebGLRenderer/;
  while (stack.length > 0) {
    const dir = stack.pop()!;
    let entries: fs.Dirent[];
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (entry.name === 'node_modules' || entry.name === '.git' || entry.name === 'lib') continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        stack.push(full);
      } else if (/\.(tsx?|jsx?)$/i.test(entry.name)) {
        try {
          if (webglRe.test(fs.readFileSync(full, 'utf8'))) return true;
        } catch {
          // Ignore unreadable file
        }
      }
    }
  }
  return false;
}

const usesWebGL = projectUsesWebGL(path.join(process.cwd(), 'src'));

Config.setBrowserExecutable('/usr/bin/chromium');
Config.setChromiumOpenGlRenderer(usesWebGL ? 'swangle' : 'swiftshader');
Config.setVideoImageFormat('jpeg');
Config.setOverwriteOutput(true);
Config.setConcurrency(usesWebGL ? 2 : 3);
Config.setCodec('h264');
Config.setPixelFormat('yuv420p');
Config.overrideWebpackConfig((currentConfiguration) => ({
  ...currentConfiguration,
  cache: {
    type: 'filesystem',
    cacheDirectory: '/tmp/remotion-webpack-cache',
  },
}));
