// Fact:    additionalContext from PostToolUse reaches the model with the tool result.
// Source:  https://code.claude.com/docs/en/hooks#add-context-for-claude
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/post-tool-use
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { activeFeature, call, newProject, plays, session } from '../lib.mjs';

test('editing a file that is evidence for a passed feature is pointed out with the result', async (t) => {
  const passed = { ...activeFeature, status: 'pass', evidence: { timestamp: '2026-12-01T00:00:00Z', commit: 'abc1234', artifacts: ['src/pay.js'] } };
  const project = newProject(t, { feature: passed, files: { 'src/pay.js': 'export const pay = 1;\n' } });
  const respond = plays(
    call('Read', { file_path: `${project}/src/pay.js` }),
    call('Edit', { file_path: `${project}/src/pay.js`, old_string: 'pay = 1', new_string: 'pay = 2' }),
  );
  const run = await session(t, { project, prompts: ['raise the price'], respond, args: ['--permission-mode', 'acceptEdits'] });
  assert.match(run.requests[2].text, /Regression risk: file 'src\/pay\.js'/);
});
