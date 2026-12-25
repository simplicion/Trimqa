/**
 * Exports all built-in skills and the sandbox tool capabilities manifest from
 * apps/backend/src/api/v1/video-agent/video-agent-skills-catalog.ts into
 * services/render-worker/sandbox/video-skills/ so headless CLI agents inside
 * the Docker sandbox can explore and self-select every skill cleanly on disk.
 */
import fs from 'node:fs';
import path from 'node:path';
import {
  BUILT_IN_VIDEO_SKILLS,
  SANDBOX_TOOL_CAPABILITIES,
} from '../apps/backend/src/api/v1/video-agent/video-agent-skills-catalog';

const outDir = path.resolve(process.cwd(), 'services/render-worker/sandbox/video-skills');
fs.mkdirSync(outDir, { recursive: true });

// Remove stale .md files first so deleted/renamed skills never linger.
for (const entry of fs.readdirSync(outDir)) {
  if (entry.endsWith('.md')) {
    fs.unlinkSync(path.join(outDir, entry));
  }
}

for (const skill of BUILT_IN_VIDEO_SKILLS) {
  const md = [
    `---`,
    `slug: ${skill.slug}`,
    `name: ${skill.name}`,
    `category: ${skill.category}`,
    `isBase: ${skill.isBase}`,
    `tags: ${skill.tags.join(', ')}`,
    `---`,
    '',
    skill.instructionsMd,
    '',
  ].join('\n');
  fs.writeFileSync(path.join(outDir, `${skill.slug}.md`), md, 'utf8');
}

const indexLines = [
  '# Trimqa Sandbox Video Skills Directory (`/opt/video-skills`)',
  '',
  'Explore and `cat /opt/video-skills/<slug>.md` whenever the user prompt calls for any domain capability.',
  '',
  '| Slug | Category | Base | Description |',
  '| :--- | :--- | :---: | :--- |',
  ...BUILT_IN_VIDEO_SKILLS.map(
    (s) => `| \`${s.slug}\` | \`${s.category}\` | ${s.isBase ? 'YES' : 'auto/opt'} | ${s.description.replace(/\|/g, '/')} |`
  ),
  '',
];
fs.writeFileSync(path.join(outDir, 'INDEX.md'), indexLines.join('\n'), 'utf8');

const manifest = {
  generatedAt: new Date().toISOString(),
  totalSkills: BUILT_IN_VIDEO_SKILLS.length,
  baseSkills: BUILT_IN_VIDEO_SKILLS.filter((s) => s.isBase).map((s) => s.slug),
  tools: SANDBOX_TOOL_CAPABILITIES,
};
fs.writeFileSync(path.join(outDir, 'CAPABILITIES.json'), JSON.stringify(manifest, null, 2) + '\n', 'utf8');

console.log(`Exported ${BUILT_IN_VIDEO_SKILLS.length} skills & ${SANDBOX_TOOL_CAPABILITIES.length} tools -> ${outDir}`);
