// Fact:    Every request lists the skills, commands and subagents the model can choose, one
//          line each: "- plugin:name: description", and "(Tools: ...)" after a subagent.
//          A skill or command with `disable-model-invocation: true` is not listed.
// Source:  https://code.claude.com/docs/en/skills#control-who-invokes-a-skill
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  scripts/measure-context.sh
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { additionalContext, newProject, script, session } from '../lib.mjs';

test('what measure-context.sh counts is what a session carries from this plugin, and all of it', async (t) => {
  const project = newProject(t, { anchored: false, files: { 'a.txt': 'a\n' } });
  const run = await session(t, { project, prompts: ['hello'] });
  const counted = script(project, 'measure-context.sh', '--list').split('\n').filter(Boolean);
  const { system, text } = run.requests[0];
  const startUp = additionalContext(run.hooks.find((h) => h.event === 'SessionStart'));

  assert.ok(counted.length > 10, `only ${counted.length} lines`);
  let rest = `${system}\n${text}`;
  for (const line of [...counted, startUp]) {
    assert.ok(rest.includes(line), `not in the session: ${line}`);
    rest = rest.replace(line, '');
  }
  assert.ok(!rest.includes('harness-anchor'), `not counted: ${rest.match(/.*harness-anchor.*/)?.[0]}`);
});
