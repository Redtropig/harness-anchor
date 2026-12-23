// Fact:    A plugin's subagent is started by plugin:name only. It gets the tools its
//          frontmatter lists and no others, so no Skill tool and no web access here.
// Source:  https://code.claude.com/docs/en/sub-agents
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  agents/
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PLUGIN_ROOT, call, newProject, say, session } from '../lib.mjs';

const agents = readdirSync(`${PLUGIN_ROOT}/agents`).map((file) => file.replace(/\.md$/, ''));

/** Dispatches one subagent and returns its first request, or undefined if it never started. */
async function start(t, name, subagent_type) {
  const title = readFileSync(`${PLUGIN_ROOT}/agents/${name}.md`, 'utf8').match(/^# .+$/m)[0];
  let dispatched = false;
  const respond = ({ system, tools }) => {
    if (system.includes(title) || dispatched || !tools.includes('Agent')) return say('Done.');
    dispatched = true;
    return call('Agent', { subagent_type, description: 'Test', prompt: 'Go.', run_in_background: false });
  };
  const run = await session(t, { project: newProject(t), prompts: ['go'], respond });
  return run.requests.find((request) => request.system.includes(title));
}

for (const name of agents) {
  test(`${name} starts, and is told nothing it cannot do`, async (t) => {
    const request = await start(t, name, `harness-anchor:${name}`);
    assert.ok(request, 'it did not start');
    assert.ok(!request.system.includes('${'), 'a variable in its instructions was not replaced');
    assert.ok(!request.tools.includes('Skill') && !request.tools.includes('WebSearch'));
    assert.ok(!request.system.includes('docs-lookup'), 'it is told to follow a skill it cannot load');
    assert.ok(!request.tools.includes('Agent'), 'it could start subagents of its own');
  });
}

test('the short name of a subagent starts nothing', async (t) => {
  assert.equal(await start(t, 'verification-runner', 'verification-runner'), undefined);
});
