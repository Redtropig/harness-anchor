// Fact:    A failed tool call fires PostToolUseFailure, not PostToolUse, and the hook's
//          additionalContext reaches the model with the error.
// Source:  https://code.claude.com/docs/en/hooks#posttoolusefailure
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/post-tool-use-failure
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { call, newProject, plays, session } from '../lib.mjs';

const NUDGE = /has failed 3 times/g;
const failing = (description) => call('Bash', { command: 'cat src/missing.js', description });
const nudges = (request) => (request.text.match(NUDGE) ?? []).length;
const args = ['--allowedTools', 'Bash,Write'];

test('the third identical failure is pointed out, once, however the call is described', async (t) => {
  const respond = plays(...['Show it', 'Show the file', 'Try again', 'Once more', 'And again'].map(failing));
  const run = await session(t, { project: newProject(t), prompts: ['show me the file'], respond, args });
  assert.deepEqual(run.requests.map(nudges), [0, 0, 0, 1, 1, 1]);
});

test('failures with a change to the code in between are not pointed out', async (t) => {
  const project = newProject(t);
  const change = (n) => call('Write', { file_path: `${project}/src/other.js`, content: `export const n = ${n};\n` });
  const respond = plays(failing('1'), change(1), failing('2'), change(2), failing('3'), change(3), failing('4'));
  const run = await session(t, { project, prompts: ['make it work'], respond, args });
  assert.equal(run.requests.length, 8);
  assert.equal(nudges(run.requests.at(-1)), 0);
});
