// Fact:    What a PreCompact hook prints is added to the instructions for the compaction
//          summary. Its systemMessage is discarded.
// Source:  https://code.claude.com/docs/en/hooks#precompact
// Checked: 2026-12-23, Claude Code 2.1.355
// Guards:  hooks/pre-compact
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { activeFeature, newProject, say, session } from '../lib.mjs';

const OURS = 'This project tracks its work with harness-anchor.';
// Long enough that there is something to summarise.
const respond = ({ text }) =>
  say(/detailed summary/i.test(text) ? '<summary>1. The user asked how checkout works.</summary>' : 'Checkout validates the cart, then charges the card. '.repeat(100));

async function summaryRequest(t, project, compact = '/compact') {
  const run = await session(t, { project, prompts: ['how does checkout work?', compact], respond });
  assert.equal(run.requests.length, 2, 'expected one answer and one summary');
  return run.requests[1].text;
}

test('the summary is told what to keep for this project', async (t) => {
  const text = await summaryRequest(t, newProject(t, { feature: activeFeature }));
  assert.ok(text.includes(OURS));
  assert.ok(text.includes('checkout: Checkout'), 'the active feature is not named');
  assert.ok(!text.includes('systemMessage'), 'hook JSON leaked into the instructions');
});

test('what the user asked the summary to focus on is still there', async (t) => {
  const text = await summaryRequest(t, newProject(t, { feature: activeFeature }), '/compact focus on the refund rules');
  assert.ok(text.includes('focus on the refund rules'));
  assert.ok(text.includes(OURS));
});

test('a project that is not anchored adds nothing', async (t) => {
  const text = await summaryRequest(t, newProject(t, { anchored: false, files: { 'a.txt': 'a\n' } }));
  assert.ok(!text.includes(OURS) && !text.includes('systemMessage'));
});
