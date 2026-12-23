// Fact:    additionalContext from PostToolUse reaches the model with the tool result. After an
//          edit, the hook is given what was in the file before, as tool_response.originalFile.
// Source:  https://code.claude.com/docs/en/hooks#add-context-for-claude
//          The field is not documented; without it the hook only looks at ids and status.
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/post-tool-use
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { activeFeature, call, commit, newProject, plays, session, write } from '../lib.mjs';

const args = ['--permission-mode', 'acceptEdits', '--allowedTools', 'Bash,Read'];
const runs = (run) => run.hooks.filter((hook) => hook.event === 'PostToolUse').length;

test('changing a file that is evidence for a passed feature is pointed out with the result', async (t) => {
  const passed = { ...activeFeature, status: 'pass', evidence: { timestamp: '2026-12-01T00:00:00Z', commit: 'abc1234', artifacts: ['docs/pay.md'] } };
  const project = newProject(t, { feature: passed, files: { 'docs/pay.md': 'Paid.\n' } });
  const respond = plays(
    call('Read', { file_path: `${project}/docs/pay.md` }),
    call('Edit', { file_path: `${project}/docs/pay.md`, old_string: 'Paid.', new_string: 'Not paid.' }),
  );
  const run = await session(t, { project, prompts: ['correct the note'], respond, args });
  assert.match(run.requests[2].text, /docs\/pay\.md.*evidence.*'checkout'/);
});

test('the hook runs after an edit, and not after a command or a read', async (t) => {
  const project = newProject(t, { feature: activeFeature });
  const respond = plays(
    call('Bash', { command: 'ls', description: 'List' }),
    call('Read', { file_path: `${project}/AGENTS.md` }),
    call('Write', { file_path: `${project}/src/new.js`, content: 'export const n = 1;\n' }),
  );
  const run = await session(t, { project, prompts: ['add a module'], respond, args });
  assert.equal(run.requests.length, 4);
  assert.equal(runs(run), 1);
  assert.ok(!run.requests[3].text.includes('harness-anchor PostToolUse'), 'ordinary work was commented on');
});

test('a feature that is marked pass without evidence is answered at once, and only that one', async (t) => {
  const old = { ...activeFeature, id: 'cart', status: 'pass' }; // nobody asked for evidence then
  const project = newProject(t);
  write(project, { 'feature_list.json': JSON.stringify({ project: 'demo', features: [old, activeFeature] }, null, 2) });
  commit(project, 'two features');
  const respond = plays(
    call('Read', { file_path: `${project}/feature_list.json` }),
    call('Edit', { file_path: `${project}/feature_list.json`, old_string: '"in-progress"', new_string: '"pass"' }),
  );
  const run = await session(t, { project, prompts: ['it is done'], respond, args });
  assert.match(run.requests[2].text, /'checkout' is marked pass, but:\n- no evidence for any of its done_criteria/);
  assert.match(run.requests[2].text, /node ".*\/scripts\/evidence\.mjs" run --feature/);
  assert.ok(!run.requests[2].text.includes("'cart' is marked pass"), 'an old problem came up again');
});
