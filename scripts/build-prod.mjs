/**
 * Compiles Trimqa Node production entrypoints (`server.ts`, `media-worker.ts`, `render-worker/src/index.ts`)
 * into standalone CommonJS `.cjs` bundles via esbuild so PM2 runs compiled JS without `tsx` runtime overhead.
 *
 * Workspace packages (`@workspace/*`) are bundled cleanly; third-party `node_modules` and Prisma's
 * native `generated/client` stay external so native addons (`@napi-rs/canvas`, Prisma engines) resolve naturally.
 */
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const esbuild = require('esbuild');

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..');

const WORKSPACE_ALIASES = new Map([
    ['@workspace/db', path.join(ROOT, 'packages/db/src/index.ts')],
    ['@workspace/social-media', path.join(ROOT, 'packages/domains/social-media/src/index.ts')],
    ['@workspace/ai', path.join(ROOT, 'packages/domains/ai/src/index.ts')],
    ['@workspace/ai/agent-runs', path.join(ROOT, 'packages/domains/ai/src/agent-runs/index.ts')],
    ['@workspace/ai/content/multilingual', path.join(ROOT, 'packages/domains/ai/src/content/multilingual.ts')],
    ['@workspace/video-contracts', path.join(ROOT, 'packages/video-contracts/src/index.ts')],
    ['@workspace/video-engine-runtime', path.join(ROOT, 'packages/video-engine-runtime/src/index.ts')],
]);

function trimqaBundlerPlugin(outfile) {
    const generatedClientRel = path
        .relative(path.dirname(outfile), path.join(ROOT, 'packages/db/generated/client'))
        .replace(/\\/g, '/');

    return {
        name: 'trimqa-workspace-bundler',
        setup(build) {
            // Keep Prisma's native generated client external using exact relative path from each outfile.
            build.onResolve({ filter: /generated\/client(?:\/index(?:\.js)?)?$/ }, () => ({
                path: generatedClientRel.startsWith('.') ? generatedClientRel : `./${generatedClientRel}`,
                external: true,
            }));

            build.onResolve({ filter: /.*/ }, (args) => {
                if (WORKSPACE_ALIASES.has(args.path)) {
                    return { path: WORKSPACE_ALIASES.get(args.path) };
                }
                if (args.path.startsWith('@workspace/')) {
                    const rest = args.path.slice('@workspace/'.length);
                    const slash = rest.indexOf('/');
                    const pkg = slash === -1 ? rest : rest.slice(0, slash);
                    const sub = slash === -1 ? '' : rest.slice(slash + 1);
                    const bases = [
                        path.join(ROOT, 'packages', pkg),
                        path.join(ROOT, 'packages/domains', pkg),
                    ];
                    const candidates = [];
                    for (const base of bases) {
                        if (!sub) {
                            candidates.push(path.join(base, 'src', 'index.ts'));
                        } else {
                            candidates.push(
                                path.join(base, 'src', `${sub}.ts`),
                                path.join(base, 'src', `${sub}.tsx`),
                                path.join(base, 'src', sub, 'index.ts'),
                                path.join(base, sub),
                            );
                        }
                    }
                    const found = candidates.find((p) => fs.existsSync(p) && fs.statSync(p).isFile());
                    if (found) return { path: found };
                }
                // Externalize third-party packages; let esbuild resolve relative/absolute files.
                if (!args.path.startsWith('.') && !path.isAbsolute(args.path)) {
                    return { path: args.path, external: true };
                }
                return null;
            });
        },
    };
}

const TARGETS = [
    {
        name: 'backend-server',
        entry: path.join(ROOT, 'apps/backend/src/server.ts'),
        outfile: path.join(ROOT, 'apps/backend/dist/server.cjs'),
    },
    {
        name: 'media-worker',
        entry: path.join(ROOT, 'apps/backend/src/workers/media-worker.ts'),
        outfile: path.join(ROOT, 'apps/backend/dist/media-worker.cjs'),
    },
    {
        name: 'render-worker',
        entry: path.join(ROOT, 'services/render-worker/src/index.ts'),
        outfile: path.join(ROOT, 'services/render-worker/dist/index.cjs'),
    },
];

const requested = new Set(process.argv.slice(2).filter((a) => !a.startsWith('-')));

async function main() {
    for (const target of TARGETS) {
        if (requested.size > 0 && !requested.has(target.name)) continue;
        fs.mkdirSync(path.dirname(target.outfile), { recursive: true });
        const t0 = Date.now();
        await esbuild.build({
            entryPoints: [target.entry],
            outfile: target.outfile,
            bundle: true,
            platform: 'node',
            target: 'node20',
            format: 'cjs',
            sourcemap: false,
            minify: false,
            logLevel: 'warning',
            plugins: [trimqaBundlerPlugin(target.outfile)],
        });
        const kb = Math.round(fs.statSync(target.outfile).size / 1024);
        console.log(`[build-prod] ${target.name} -> ${path.relative(ROOT, target.outfile)} (${kb} KB, ${Date.now() - t0}ms)`);
    }
}

main().catch((err) => {
    console.error('[build-prod] Failed:', err);
    process.exit(1);
});
