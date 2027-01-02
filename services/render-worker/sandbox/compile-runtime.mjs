#!/usr/bin/env node
/**
 * Build-time Docker optimizer: compiles heavy starter libraries (including 19,299-line captionTemplates.ts
 * and 2,400-line 3D shader helpers) into node_modules/@trimqa/runtime/ with clean .d.ts declarations,
 * then replaces /opt/template-remotion/src/lib/* with tiny 1-line barrel shims so CLI agents only see
 * < 400 lines inside /workspace/project/src/ with ZERO capability loss.
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

function runNpxTsc(args, cwd) {
  if (process.platform === 'win32') {
    execFileSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'npx.cmd', ...args], { cwd, stdio: 'inherit' });
  } else {
    execFileSync('npx', args, { cwd, stdio: 'inherit' });
  }
}
const ROOT = process.env.TRIMQA_TEMPLATE_REMOTION_ROOT || '/opt/template-remotion';
const LIB_DIR = path.join(ROOT, 'src', 'lib');
const RUNTIME_PKG_DIR = path.join(ROOT, 'node_modules', '@trimqa', 'runtime');
const BACKUP_RAW_DIR = process.env.TRIMQA_RUNTIME_BACKUP_DIR || '/opt/trimqa-runtime-src';

if (!fs.existsSync(LIB_DIR)) {
  console.error(`[compile-runtime] Missing ${LIB_DIR}`);
  process.exit(1);
}

// 1. Preserve raw captionTemplates.ts for caption_editor_runner.py font lookup
fs.mkdirSync(BACKUP_RAW_DIR, { recursive: true });
const rawCapTpl = path.join(LIB_DIR, 'captionTemplates.ts');
if (fs.existsSync(rawCapTpl)) {
  fs.copyFileSync(rawCapTpl, path.join(BACKUP_RAW_DIR, 'captionTemplates.ts'));
}

// 2. Compile src/lib + CaptionEditorComp.tsx cleanly via tsc
const tsConfigRuntime = {
  compilerOptions: {
    target: 'ES2022',
    module: 'ESNext',
    moduleResolution: 'bundler',
    jsx: 'react-jsx',
    declaration: true,
    outDir: RUNTIME_PKG_DIR,
    rootDir: path.join(ROOT, 'src'),
    strict: false,
    esModuleInterop: true,
    skipLibCheck: true,
  },
  include: ['src/lib/**/*', 'src/CaptionEditorComp.tsx'],
};

const cfgPath = path.join(ROOT, 'tsconfig.runtime.json');
fs.writeFileSync(cfgPath, JSON.stringify(tsConfigRuntime, null, 2));

runNpxTsc(['tsc', '-p', cfgPath], ROOT);
fs.rmSync(cfgPath, { force: true });

// 3. Emit root barrel index.js + index.d.ts + package.json inside @trimqa/runtime for ESM/Bundler resolution
const BARREL_STEMS = [
  'CaptionOverlay',
  'captionTemplates',
  'gsapTimeline',
  'HyperFrameCards',
  'motionPrimitives',
  'proTemplatesCatalog',
  'shortcraftPrimitives',
  'SpeakingCharacter',
];
fs.writeFileSync(
  path.join(RUNTIME_PKG_DIR, 'index.js'),
  BARREL_STEMS.map((s) => `export * from './lib/${s}.js';`).join('\n') + '\n',
  'utf8'
);
fs.writeFileSync(
  path.join(RUNTIME_PKG_DIR, 'index.d.ts'),
  BARREL_STEMS.map((s) => `export * from './lib/${s}';`).join('\n') + '\n',
  'utf8'
);
fs.writeFileSync(
  path.join(RUNTIME_PKG_DIR, 'package.json'),
  JSON.stringify(
    {
      name: '@trimqa/runtime',
      version: '1.0.0',
      type: 'module',
      types: './index.d.ts',
      main: './index.js',
      exports: {
        '.': {
          types: './index.d.ts',
          default: './index.js',
        },
        './*': {
          types: './*.d.ts',
          default: './*.js',
        },
      },
    },
    null,
    2
  )
);

// 4. Replace every heavy file in src/lib/* with a clean 2-line barrel re-export
for (const entry of fs.readdirSync(LIB_DIR)) {
  if (!entry.endsWith('.ts') && !entry.endsWith('.tsx')) continue;
  const stem = entry.replace(/\.(tsx|ts)$/, '');
  const full = path.join(LIB_DIR, entry);
  // Keep types intact via @trimqa/runtime/lib/<stem> while reducing workspace line count by >95%
  fs.writeFileSync(full, `export * from '@trimqa/runtime/lib/${stem}';\n`, 'utf8');
}

// Replace CaptionEditorComp.tsx in src/ with 1-line barrel shim too
const capComp = path.join(ROOT, 'src', 'CaptionEditorComp.tsx');
if (fs.existsSync(capComp)) {
  fs.writeFileSync(capComp, `export * from '@trimqa/runtime/CaptionEditorComp';\n`, 'utf8');
}

// 5. Verify full template still typechecks cleanly against the @trimqa/runtime declarations
runNpxTsc(['tsc', '--noEmit'], ROOT);
console.log('[compile-runtime] Successfully compiled @trimqa/runtime and verified tsc.');
