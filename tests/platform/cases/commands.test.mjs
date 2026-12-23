// Fact:    A plugin's commands are skills named plugin:command. Only that full name runs them,
//          and the model can run them itself with the Skill tool.
// Source:  https://code.claude.com/docs/en/skills (custom commands are merged into skills)
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  commands/
import assert from 'node:assert/strict';
import { readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PLUGIN_ROOT, call, newProject, plays, session } from '../lib.mjs';

const commands = readdirSync(`${PLUGIN_ROOT}/commands`).map((file) => file.replace(/\.md$/, ''));
const heading = (name) => `# /harness-anchor:${name}\n`;

test('every command is offered to the model under its full name', async (t) => {
  const run = await session(t, { project: newProject(t), prompts: ['hello'] });
  for (const name of commands) assert.ok(run.requests[0].text.includes(`harness-anchor:${name}`), `not offered: ${name}`);
});

test('a typed full name runs our command', async (t) => {
  const run = await session(t, { project: newProject(t), prompts: ['/harness-anchor:status'] });
  assert.ok(run.requests[0].text.includes(heading('status')));
});

test('the short name /verify belongs to Claude Code, not to us', async (t) => {
  const run = await session(t, { project: newProject(t), prompts: ['/verify'] });
  assert.ok(!run.requests.some((request) => request.text.includes(heading('verify'))));
});

test('the model can run a command with the Skill tool', async (t) => {
  const respond = plays(call('Skill', { skill: 'harness-anchor:status' }));
  // Without this permission the user is asked first, which a scripted session cannot answer.
  const args = ['--allowedTools', 'Skill'];
  const run = await session(t, { project: newProject(t), prompts: ['where are we?'], respond, args });
  assert.ok(!run.requests[0].text.includes(heading('status')));
  assert.ok(run.requests[1].text.includes(heading('status')));
});
