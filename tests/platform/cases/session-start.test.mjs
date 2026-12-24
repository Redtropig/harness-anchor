// Fact:    A hook's additionalContext reaches the model whole up to 10,000 characters. When a
//          session is resumed or forked, the text from its start is still in the conversation,
//          and a hook's new text is added to it. A compaction removes the old text. What a
//          hook has added is in the transcript, whose path every hook is given. The transcript
//          of a forked session does not exist yet when it starts. When the agent has gone into
//          a worktree, `cwd` says so and CLAUDE_PROJECT_DIR does not. A plugin's folder has its
//          version in its name.
// Source:  https://code.claude.com/docs/en/hooks#json-output, and tried out
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/session-start
import assert from 'node:assert/strict';
import { cpSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { PLUGIN_ROOT, activeFeature, additionalContext, call, commit, newProject, plays, say, script, session, tempDir, write } from '../lib.mjs';

const rules = readFileSync(`${PLUGIN_ROOT}/hooks/rules.md`, 'utf8').trim().replaceAll('${CLAUDE_PLUGIN_ROOT}', PLUGIN_ROOT);
const STATE = '<harness-anchor-state>';
const times = (text, part) => text.split(part).length - 1;
const startUp = (run) => additionalContext(run.hooks.find((h) => h.event === 'SessionStart'));

test('the model receives the start-up text whole, however much the files say', async (t) => {
  const long = '结算 '.repeat(3000);
  const project = newProject(t, { feature: { ...activeFeature, name: long } });
  write(project, { 'session-handoff.md': `## Next action\n\n${long}\n`, 'progress.md': long.repeat(10), 'golden-rules.md': `### GR-1 — ${long}\n` });
  const run = await session(t, { project, prompts: ['hello'] });
  assert.ok(startUp(run).length > 0, 'the hook printed nothing');
  assert.ok(run.requests[0].text.includes(startUp(run)), 'the model did not get all of it');
  assert.equal(times(run.requests[0].text, rules), 1);
});

test('a project that does not use the plugin gets one line, and none when it is resumed', async (t) => {
  const project = newProject(t, { anchored: false, files: { 'a.txt': 'a\n' } });
  const first = await session(t, { project, prompts: ['hello'] });
  assert.match(startUp(first), /^harness-anchor is installed.*$/);
  const second = await session(t, { project, prompts: ['go on'], resume: first });
  assert.equal(startUp(second), '');
});

test('a resumed session gets the state of now, and the rules only once', async (t) => {
  const project = newProject(t, { feature: activeFeature });
  const first = await session(t, { project, prompts: ['hello'] });
  write(project, { 'session-handoff.md': '## Next action\n\nTalk to the bank.\n' });
  commit(project, 'another day');
  const { text } = (await session(t, { project, prompts: ['go on'], resume: first })).requests[0];
  assert.equal(times(text, STATE), 2);
  assert.ok(text.lastIndexOf('Talk to the bank.') > text.lastIndexOf(STATE), 'the newer state does not have the new action');
  assert.equal(times(text, rules), 1);
});

test('so does a forked one', async (t) => {
  const project = newProject(t, { feature: activeFeature });
  const first = await session(t, { project, prompts: ['hello'] });
  const { text } = (await session(t, { project, prompts: ['go on'], resume: first, args: ['--fork-session'] })).requests[0];
  assert.equal(times(text, STATE), 2);
  assert.equal(times(text, rules), 1);
});

test('a session in which the project was set up gets the rules when it is resumed', async (t) => {
  const project = newProject(t, { anchored: false, files: { 'a.txt': 'a\n' } });
  const first = await session(t, { project, prompts: ['hello'] });
  script(project, 'scaffold.sh', '--target', project);
  const second = await session(t, { project, prompts: ['go on'], resume: first });
  assert.equal(times(second.requests[0].text, rules), 1);
  const third = await session(t, { project, prompts: ['go on'], resume: second });
  assert.equal(times(third.requests[0].text, rules), 1);
});

test('after a compaction the state and the rules are there, once', async (t) => {
  const respond = ({ text }) => say(/detailed summary/i.test(text) ? '<summary>1. Nothing yet.</summary>' : 'Checkout charges the card. '.repeat(100));
  const run = await session(t, { project: newProject(t, { feature: activeFeature }), prompts: ['hello', '/compact', 'go on'], respond });
  const { text } = run.requests.at(-1);
  assert.equal(times(text, STATE), 1);
  assert.equal(times(text, rules), 1);
  assert.ok(text.includes('Just compacted:'));
});

test('the commands of the first rule run as the model is given them', async (t) => {
  const command = ({ text }) => text.match(/`(node "[^"]+") run --criterion 1,2 -- <command>`/)?.[1];
  const respond = plays(
    (request) => call('Bash', { command: `${command(request)} run --criterion 1 -- echo paid`, description: 'Check it' }),
    (request) => call('Bash', { command: `${command(request)} pass`, description: 'Mark it' }),
  );
  const run = await session(t, { project: newProject(t, { feature: activeFeature }), prompts: ['finish it'], respond, args: ['--allowedTools', 'Bash'] });
  assert.match(run.requests[1].text, /entered for 'checkout', criterion 1/);
  assert.match(run.requests[2].text, /'checkout' is pass: 1 of 1 criteria have evidence/);
});

test('after the plugin was updated, a resumed session is given the command of the new version', async (t) => {
  const cache = tempDir(t, 'cache');
  const versions = ['0.0.1', '0.0.2'].map((version) => path.join(cache, version));
  for (const to of versions) for (const part of ['.claude-plugin', 'hooks', 'scripts']) cpSync(path.join(PLUGIN_ROOT, part), path.join(to, part), { recursive: true });
  const project = newProject(t, { feature: activeFeature });
  const first = await session(t, { project, prompts: ['hello'], plugin: versions[0] });
  const { text } = (await session(t, { project, prompts: ['go on'], plugin: versions[1], resume: first })).requests[0];
  assert.equal(text.match(/node "([^"]+)\/scripts\/evidence\.mjs" run --criterion 1,2/g)?.at(-1)?.includes(versions[1]), true);
});

test('in a worktree that the agent has entered, a compaction brings the state of that one', async (t) => {
  const project = newProject(t);
  const ledger = (one, two) => JSON.stringify({ project: 'demo', features: [{ ...activeFeature, status: one, blockedReason: 'r' }, { ...activeFeature, id: 'coupons', name: 'Coupons', status: two }] });
  write(project, { 'feature_list.json': ledger('in-progress', 'planned') });
  commit(project, 'two features');
  const steps = plays(
    call('EnterWorktree', { name: 'fix' }),
    call('Bash', { command: `printf '%s' '${ledger('blocked', 'in-progress')}' > feature_list.json`, description: 'Go on with the other one' }),
    say('Coupons it is. '.repeat(100)),
  );
  const respond = (request) => (/detailed summary/i.test(request.text) ? say('<summary>1. Nothing yet.</summary>') : steps(request));
  const run = await session(t, { project, prompts: ['work in a worktree', '/compact', 'go on'], respond, args: ['--allowedTools', 'Bash,EnterWorktree'] });
  const states = run.hooks.filter((h) => h.event === 'SessionStart').map(additionalContext);
  assert.match(states[0], /Active feature: +checkout: Checkout/);
  assert.match(states.at(-1), /Just compacted:[\s\S]*Active feature: +coupons: Coupons/);
});
