// Fact:    /goal takes a condition of up to 4,000 characters. After every turn a model without
//          tools judges it by the conversation alone, and Claude goes on until it is met.
// Source:  https://code.claude.com/docs/en/goal
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  scripts/evidence.mjs (goal), which prints such a condition for /status
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { activeFeature, newProject, say, script, session } from '../lib.mjs';

test('the line for /goal is taken as it is, and judged after every turn', async (t) => {
  const feature = { ...activeFeature, done_criteria: ['Card payments work', 'The receipt says "paid" (in `EUR`)'] };
  const project = newProject(t, { feature });
  const line = script(project, 'evidence.mjs', 'goal').trim();
  let judged = 0;
  const run = await session(t, {
    project,
    prompts: [line],
    respond: ({ tools }) => (tools.length ? say('Working.') : say(JSON.stringify({ ok: ++judged === 2, reason: 'as scripted' }))),
  });
  const judge = run.requests.filter(({ tools }) => !tools.length);
  assert.equal(judge.length, 2, 'the first "not yet" should have started another turn');
  assert.ok(judge[0].text.includes(`Condition: ${line.slice('/goal '.length)}`), 'the condition did not arrive as it was written');
});
