// Fact:    `allowed-tools` in a command does not limit it. It lets the agent use these tools without
//          a question, for the rest of the turn, also if the agent has started the command itself.
// Source:  https://code.claude.com/docs/en/skills#pre-approve-tools-for-a-skill
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  commands/
import assert from 'node:assert/strict';
import { existsSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { PLUGIN_ROOT, activeFeature, call, newProject, plays, runsBlockOf, session } from '../lib.mjs';

const commands = readdirSync(`${PLUGIN_ROOT}/commands`).map((file) => file.replace(/\.md$/, ''));
const other = call('Bash', { command: 'python3 -c \'open("made", "w")\'', description: 'Something else' });

for (const name of commands) {
  test(`after /${name}, the user is still asked before a shell command`, async (t) => {
    const project = newProject(t, { feature: activeFeature });
    await session(t, { project, prompts: [`/harness-anchor:${name}`], respond: plays(other) });
    assert.ok(!existsSync(path.join(project, 'made')), 'it ran without a question');
  });
}

test('nor does a command that the agent has started itself let it do more', async (t) => {
  const project = newProject(t, { feature: activeFeature });
  const respond = plays(call('Skill', { skill: 'harness-anchor:status' }), other);
  await session(t, { project, prompts: ['where are we?'], respond, args: ['--allowedTools', 'Skill'] });
  assert.ok(!existsSync(path.join(project, 'made')), 'it ran without a question');
});

test('/status may run its own script, which only reads', async (t) => {
  const run = await session(t, { project: newProject(t, { feature: activeFeature }), prompts: ['/harness-anchor:status'], respond: plays(runsBlockOf('status')) });
  assert.match(run.requests[1].text, /- \*\*checkout\*\*: Checkout/);
});
