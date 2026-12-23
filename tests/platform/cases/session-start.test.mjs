// Fact:    A hook's additionalContext over 10,000 characters does not reach the model. It gets
//          a file path and a 2,000-character preview instead.
// Source:  https://code.claude.com/docs/en/hooks#json-output (since Claude Code 2.1.89)
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/session-start
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PLUGIN_ROOT, additionalContext, newProject, session } from '../lib.mjs';

const sources = (dirs, perDir, name = (d) => `feature${d}`, extension = 'js') =>
  Object.fromEntries(
    Array.from({ length: dirs * perDir }, (_, i) => {
      const [d, f] = [Math.floor(i / perDir) + 1, (i % perDir) + 1];
      return [`src/${name(d)}/part${f}.${extension}`, `// part ${f} of ${name(d)}: one well-defined slice of the checkout flow\n`];
    }),
  );

// Each has more to say than fits, so the file index has to give way to the rules.
const projects = {
  '60 files': sources(5, 12),
  '300 directories': sources(300, 2),
  'a C++ project': { 'CMakeLists.txt': 'cmake_minimum_required(VERSION 3.20)\nproject(demo CXX)\n', ...sources(5, 8, undefined, 'cpp') },
  'directory names outside ASCII': sources(5, 12, (d) => `结算模块${d}`),
};

const rules = readFileSync(`${PLUGIN_ROOT}/skills/using-harness-anchor/SKILL.md`, 'utf8')
  .split('## Hard Rules')[1].split('\n## ')[0]
  .split('\n').filter((line) => /^\d+\. /.test(line));

for (const [name, files] of Object.entries(projects)) {
  test(`${name}: the model receives the start-up text whole, every rule included`, async (t) => {
    const project = newProject(t, { files, index: true });
    const run = await session(t, { project, prompts: ['hello'] });
    const sent = additionalContext(run.hooks.find((h) => h.event === 'SessionStart'));
    const received = run.requests[0].text;

    assert.ok(sent.length > 0, 'the hook printed nothing');
    assert.ok(received.includes(sent), `the hook printed ${sent.length} characters and the model did not get all of them`);
    assert.ok(rules.length > 0, 'found no numbered rules in the skill');
    for (const rule of rules) assert.ok(received.includes(rule), `missing: ${rule}`);
  });
}
