// Fact:    Claude Code reads AGENTS.md by itself only if there is no CLAUDE.md,
//          .claude/CLAUDE.md or CLAUDE.local.md in the working directory or above it.
//          An @path import is expanded in all of them, relative to the file it stands
//          in. One that leads out of the working directory needs the user's approval.
//          CLAUDE.md and .claude/CLAUDE.md are both read. HTML comments are left out.
// Source:  https://code.claude.com/docs/en/memory#agents-md
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  scripts/scaffold.sh, templates/AGENTS.md.tpl, docs/commands.md on /index-project
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { call, commit, newProject, say, script, session, write } from '../lib.mjs';

const MANUAL = '## How work is tracked'; // in our AGENTS.md
const RULE = 'Money is counted in cents, never in floats';
const addRule = (project) => {
  write(project, { 'golden-rules.md': `# Golden Rules\n\n<!-- how to use this file -->\n\n### GR-1 — ${RULE}\n- **Why / origin:** a rounding bug\n- **Check:** manual review\n` });
  commit(project, 'rule');
};
const includes = (request, ...texts) => texts.forEach((text) => assert.ok(request.text.includes(text), `not loaded: ${text}`));

test('a fresh scaffold: manual and rules are there at the start, after compaction, and in a subagent', async (t) => {
  const project = newProject(t);
  addRule(project);
  let dispatched = false;
  const respond = ({ system, text, tools }) => {
    if (/^# Coverage analyst$/m.test(system)) return say('## Coverage Report');
    if (/detailed summary/i.test(text)) return say('<summary>1. Nothing yet.</summary>');
    if (dispatched || !tools.includes('Agent')) return say('Done.');
    dispatched = true;
    return call('Agent', { subagent_type: 'harness-anchor:coverage-analyst', description: 'Coverage', prompt: 'Go.', run_in_background: false });
  };
  const run = await session(t, { project, prompts: ['check the coverage', '/compact', 'go on'], respond });
  const subagent = run.requests.find((request) => /^# Coverage analyst$/m.test(request.system));
  includes(run.requests[0], MANUAL, RULE);
  includes(subagent, MANUAL, RULE);
  includes(run.requests.at(-1), MANUAL, RULE);
  assert.ok(!run.requests[0].text.includes('how to use this file'), 'comments take up context');
});

test('a project with a CLAUDE.md: one approved line brings in the rest', async (t) => {
  const project = newProject(t, { anchored: false, files: { 'CLAUDE.md': '# House rules\n\nAnswer in French.' } });
  assert.match(script(project, 'scaffold.sh', '--target', project), /^conflicts.*CLAUDE\.md \(would add the line @AGENTS\.md\)/m);
  script(project, 'scaffold.sh', '--target', project, '--overwrite', 'CLAUDE.md');
  addRule(project);
  const run = await session(t, { project, prompts: ['hello'] });
  includes(run.requests[0], 'Answer in French.', MANUAL, RULE);
});

test('one project of several in a repository: the root imports its own manual, not this one', async (t) => {
  const files = { 'CLAUDE.md': 'We build with pnpm.\n@AGENTS.md\n', 'AGENTS.md': 'The manual of the root.\n', 'web/app.js': '// app\n' };
  const project = path.join(newProject(t, { anchored: false, files }), 'web');
  script(project, 'scaffold.sh', '--target', project);
  const run = await session(t, { project, prompts: ['hello'] });
  includes(run.requests[0], 'We build with pnpm.', MANUAL);
});

test('a CLAUDE.md that links to a shared file: following our note brings in the rest', async (t) => {
  const project = path.join(newProject(t, { anchored: false, files: { 'shared.md': 'Answer in French.\n', 'web/app.js': '// app\n' } }), 'web');
  fs.symlinkSync('../shared.md', path.join(project, 'CLAUDE.md'));
  assert.match(script(project, 'scaffold.sh', '--target', project), /^note: .*put the line @\.\.\/AGENTS\.md into \.claude\/CLAUDE\.md/m);
  write(project, { '.claude/CLAUDE.md': '@../AGENTS.md\n' });
  const run = await session(t, { project, prompts: ['hello'] });
  includes(run.requests[0], 'Answer in French.', MANUAL);
});

test('a personal CLAUDE.local.md does not hide the manual', async (t) => {
  const project = newProject(t, { files: { 'CLAUDE.local.md': 'My sandbox is on port 4000.\n' } });
  const run = await session(t, { project, prompts: ['hello'] });
  includes(run.requests[0], 'port 4000', MANUAL);
});

test('the file index is there from the start if AGENTS.md imports it', async (t) => {
  const project = newProject(t, { files: { 'src/lease.py': '"""How long a login may last."""\n' } });
  script(project, 'index-builder.mjs', '--target', project);
  const start = async () => (await session(t, { project, prompts: ['hello'] })).requests[0];
  assert.ok(!(await start()).text.includes('How long a login may last'), 'it is there without the import');
  fs.appendFileSync(path.join(project, 'AGENTS.md'), '\n@PROJECT-TOC.md\n');
  includes(await start(), 'How long a login may last');
});
