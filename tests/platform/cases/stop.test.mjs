// Fact:    Stop fires after every turn, not only at the end of a session. A Stop hook's
//          systemMessage is shown to the user and does not reach the model.
// Source:  https://code.claude.com/docs/en/hooks#stop
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/stop
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { activeFeature, commit, newProject, session, write } from '../lib.mjs';

const REMINDER = /session-handoff\.md is \d+ commits behind/;
const reminders = (run) => run.notices.filter((notice) => REMINDER.test(notice)).length;
const prompts = ['what does this project do?', 'and who uses it?', 'thanks'];

test('a handoff left behind is mentioned once, not after every turn', async (t) => {
  const project = newProject(t, { feature: activeFeature });
  for (const n of [1, 2, 3]) {
    write(project, { 'src/work.js': `export const n = ${n};\n` });
    commit(project, `work ${n}`);
  }
  const run = await session(t, { project, prompts });
  assert.equal(run.hooks.filter((hook) => hook.event === 'Stop').length, prompts.length);
  assert.equal(reminders(run), 1);
  assert.ok(!run.requests.some((request) => REMINDER.test(request.text)), 'the reminder reached the model');
});

test('an open feature alone is no reason to say anything', async (t) => {
  const run = await session(t, { project: newProject(t, { feature: activeFeature }), prompts });
  assert.deepEqual(run.notices, []);
});
