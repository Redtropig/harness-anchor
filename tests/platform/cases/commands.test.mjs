// Fact:    A plugin's commands are skills named plugin:command. Only that full name runs them.
//          The model can run them itself with the Skill tool, except those with
//          `disable-model-invocation: true`: it is not told about them, and the user can
//          still type them.
// Source:  https://code.claude.com/docs/en/skills#control-who-invokes-a-skill
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  commands/
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { PLUGIN_ROOT, activeFeature, call, newProject, plays, runsBlockOf, session } from '../lib.mjs';

const commands = readdirSync(`${PLUGIN_ROOT}/commands`).map((file) => file.replace(/\.md$/, ''));
const userOnly = (name) => /^disable-model-invocation: true$/m.test(readFileSync(`${PLUGIN_ROOT}/commands/${name}.md`, 'utf8'));
const heading = (name) => `# /harness-anchor:${name}\n`;

test('the model is offered every command under its full name, except those for the user alone', async (t) => {
  const run = await session(t, { project: newProject(t, { anchored: false, files: { 'a.txt': 'a\n' } }), prompts: ['hello'] });
  for (const name of commands) {
    assert.equal(run.requests[0].text.includes(`- harness-anchor:${name}: `), !userOnly(name), name);
  }
  // They write files into the project, so the model does not start them on its own.
  assert.deepEqual(commands.filter(userOnly), ['anchor', 'cpp-init', 'index-project']);
});

test('a command for the user alone runs when it is typed', async (t) => {
  const run = await session(t, { project: newProject(t), prompts: ['/harness-anchor:index-project'] });
  assert.ok(run.requests[0].text.includes(heading('index-project')));
});

test('a typed full name runs our command', async (t) => {
  const run = await session(t, { project: newProject(t), prompts: ['/harness-anchor:status'] });
  assert.ok(run.requests[0].text.includes(heading('status')));
});

test('the short name /verify belongs to Claude Code, not to us', async (t) => {
  const run = await session(t, { project: newProject(t), prompts: ['/verify'] });
  assert.ok(!run.requests.some((request) => request.text.includes(heading('verify'))));
});

test('in a folder below the project, the start-up text and a command mean the same project', async (t) => {
  const project = path.join(newProject(t, { feature: activeFeature, files: { 'web/app.js': '// app\n' } }), 'web');
  const run = await session(t, {
    project, prompts: ['/harness-anchor:status'], respond: plays(runsBlockOf('status')), args: ['--allowedTools', 'Bash'],
  });
  assert.match(run.requests[0].text, /Active feature: +checkout: Checkout/);
  assert.match(run.requests[1].text, /- \*\*checkout\*\*: Checkout/);
});

test('the model can run a command with the Skill tool', async (t) => {
  const respond = plays(call('Skill', { skill: 'harness-anchor:status' }));
  // Without this permission the user is asked first, which a scripted session cannot answer.
  const args = ['--allowedTools', 'Skill'];
  const run = await session(t, { project: newProject(t), prompts: ['where are we?'], respond, args });
  assert.ok(!run.requests[0].text.includes(heading('status')));
  assert.ok(run.requests[1].text.includes(heading('status')));
});
