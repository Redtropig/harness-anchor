// Fact:    ${CLAUDE_PLUGIN_ROOT} in a command, skill or subagent is replaced by the plain
//          path, without quotes, and is not set in the shell the model uses.
// Source:  https://code.claude.com/docs/en/skills#available-string-substitutions
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  commands/, skills/, agents/, templates/
import assert from 'node:assert/strict';
import { cpSync } from 'node:fs';
import { test } from 'node:test';
import { PLUGIN_ROOT, call, newProject, plays, session, tempDir } from '../lib.mjs';

test('hooks and scripts run from a plugin path with a space in it', async (t) => {
  const plugin = `${tempDir(t, 'plugin')}/Application Support/harness-anchor`;
  for (const part of ['.claude-plugin', 'agents', 'commands', 'hooks', 'scripts', 'skills', 'templates']) {
    cpSync(`${PLUGIN_ROOT}/${part}`, `${plugin}/${part}`, { recursive: true });
  }
  const firstShellBlock = ({ text }) => call('Bash', { command: text.split('# /harness-anchor:status\n')[1].match(/```bash\n([\s\S]*?)```/)[1].trim(), description: 'Run it' });
  const run = await session(t, {
    project: newProject(t), plugin, prompts: ['/harness-anchor:status'],
    respond: plays(firstShellBlock), args: ['--allowedTools', 'Bash'],
  });
  assert.match(run.requests[0].text, /<harness-anchor-state>/, 'the start-up hook did not run');
  assert.match(run.requests[1].text, /## Status — /, 'the script did not run');
});

test('the variable is empty in the shell of the model', async (t) => {
  const respond = plays(call('Bash', { command: 'echo "root=[${CLAUDE_PLUGIN_ROOT:-}]"', description: 'Show it' }));
  const run = await session(t, { project: newProject(t), prompts: ['hello'], respond, args: ['--allowedTools', 'Bash'] });
  assert.match(run.requests[1].text, /root=\[\]/);
});
