// Runs real Claude Code sessions against a scripted model on localhost, so a test can
// read exactly what the model would receive. Needs no login and makes no paid call:
// hooks, tools and context assembly are real, only the replies are written here.
import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const PLUGIN_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const CLAUDE = process.env.CLAUDE_BIN || 'claude';
const SESSION_LIMIT_MS = 90_000;

// ---- The scripted model ----

export const say = (text) => ({ type: 'text', text });
export const call = (name, input) => ({ type: 'tool_use', name, input });

/**
 * Plays the steps in order, one per request that offers tools, then says "Done."
 * A step can also be a function of the request.
 */
export function plays(...steps) {
  let next = 0;
  return (request) => {
    const step = request.tools.length ? steps[next++] : undefined;
    return (typeof step === 'function' ? step(request) : step) ?? say('Done.');
  };
}

const textOf = (content) =>
  typeof content === 'string'
    ? content
    : (content ?? [])
        .map((b) => (b.type === 'text' ? b.text : b.type === 'tool_result' ? textOf(b.content) : ''))
        .join('\n');

async function startModel(respond) {
  const requests = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => (body += chunk));
    req.on('end', () => {
      const url = req.url.split('?')[0];
      const json = (status, value) => {
        res.writeHead(status, { 'content-type': 'application/json' });
        res.end(JSON.stringify(value));
      };
      if (url.endsWith('/count_tokens')) return json(200, { input_tokens: Math.ceil(body.length / 4) });
      if (!url.endsWith('/v1/messages')) {
        return json(404, { type: 'error', error: { type: 'not_found_error', message: 'scripted model' } });
      }
      const sent = JSON.parse(body);
      const request = {
        model: sent.model,
        system: textOf(sent.system),
        messages: sent.messages,
        text: sent.messages.map((m) => textOf(m.content)).join('\n'),
        tools: (sent.tools ?? []).map((t) => t.name),
      };
      requests.push(request);
      const n = requests.length;
      const blocks = [respond(request)].flat().map((b, i) =>
        b.type === 'tool_use' ? { ...b, id: `toolu_scripted_${n}_${i}` } : b);
      const message = {
        id: `msg_scripted_${n}`, type: 'message', role: 'assistant', model: sent.model,
        content: blocks,
        stop_reason: blocks.some((b) => b.type === 'tool_use') ? 'tool_use' : 'end_turn',
        stop_sequence: null,
        usage: { input_tokens: 1000, output_tokens: 20, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 },
      };
      if (!sent.stream) return json(200, message);

      res.writeHead(200, { 'content-type': 'text/event-stream' });
      const event = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
      event('message_start', { message: { ...message, content: [], stop_reason: null } });
      blocks.forEach((block, index) => {
        const isCall = block.type === 'tool_use';
        event('content_block_start', { index, content_block: isCall ? { ...block, input: {} } : say('') });
        event('content_block_delta', {
          index,
          delta: isCall
            ? { type: 'input_json_delta', partial_json: JSON.stringify(block.input) }
            : { type: 'text_delta', text: block.text },
        });
        event('content_block_stop', { index });
      });
      event('message_delta', { delta: { stop_reason: message.stop_reason, stop_sequence: null }, usage: { output_tokens: 20 } });
      event('message_stop', {});
      res.end();
    });
  });
  await new Promise((ready) => server.listen(0, '127.0.0.1', ready));
  return { requests, url: `http://127.0.0.1:${server.address().port}`, stop: () => server.close() };
}

/** A turn that runs the first shell block of a command's text, the way it stands there. */
export const runsBlockOf = (name) => ({ text }) => call('Bash', {
  command: text.split(`# /harness-anchor:${name}\n`)[1].match(/```bash\n([\s\S]*?)```/)[1].trim(),
  description: 'Run it',
});

// ---- A session ----

/**
 * Sends `prompts` one turn at a time to a Claude Code session in `project`, or goes on with
 * the session of an earlier run if that is given as `resume`. Returns what happened:
 *   requests  every model request: { model, system, messages, text, tools }
 *   hooks     every hook run: { event, name, stdout }
 *   notices   what the user is shown outside the conversation, such as a systemMessage
 *   id, home  what it takes to resume it
 */
export async function session(t, { project, prompts, respond = () => say('Done.'), args = [], plugin = PLUGIN_ROOT, resume }) {
  const home = resume?.home ?? tempDir(t, 'home');
  const model = await startModel(respond);
  const child = spawn(
    CLAUDE,
    ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose',
      '--include-hook-events', '--plugin-dir', plugin, ...(resume ? ['--resume', resume.id] : []), ...args],
    {
      cwd: project,
      env: {
        // No LANG, as in the desktop app: the hooks have to handle text without it.
        PATH: process.env.PATH, TERM: 'dumb',
        // Everything Claude Code writes goes below `home`, so removing it leaves nothing behind.
        HOME: home, CLAUDE_CONFIG_DIR: path.join(home, 'config'), CLAUDE_CODE_TMPDIR: home, TMPDIR: home,
        ANTHROPIC_BASE_URL: model.url, ANTHROPIC_API_KEY: 'scripted-model-no-key',
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1', DISABLE_AUTOUPDATER: '1', DISABLE_TELEMETRY: '1',
      },
    },
  );
  const waiting = [...prompts];
  const sendNext = () => {
    if (!waiting.length) return child.stdin.end();
    child.stdin.write(`${JSON.stringify({ type: 'user', message: { role: 'user', content: waiting.shift() } })}\n`);
  };
  const events = [];
  let stderr = '';
  let pending = '';
  child.stdin.on('error', () => {}); // it ended early; the exit status below says how
  child.stderr.on('data', (chunk) => (stderr += chunk));
  child.stdout.on('data', (chunk) => {
    const lines = (pending + chunk).split('\n');
    pending = lines.pop();
    for (const line of lines.filter(Boolean)) {
      const event = JSON.parse(line);
      events.push(event);
      if (event.type === 'result') sendNext();
    }
  });
  sendNext();
  const timer = setTimeout(() => child.kill('SIGKILL'), SESSION_LIMIT_MS);
  const status = await new Promise((done) => child.on('close', (code, signal) => done(signal ?? code)));
  clearTimeout(timer);
  model.stop();
  if (status !== 0) throw new Error(`Claude Code ended with ${status}\n${stderr}\n${JSON.stringify(events.at(-1))}`);

  return {
    home,
    id: events.find((e) => e.session_id)?.session_id,
    requests: model.requests,
    hooks: events
      .filter((e) => e.subtype === 'hook_response')
      .map((e) => ({ event: e.hook_event, name: e.hook_name, stdout: e.stdout })),
    notices: events.filter((e) => e.subtype === 'informational').map((e) => e.content),
  };
}

/** The additionalContext a hook printed, or '' if it printed none. */
export function additionalContext(hook) {
  return hook?.stdout ? (JSON.parse(hook.stdout).hookSpecificOutput?.additionalContext ?? '') : '';
}

// ---- A project ----

export function tempDir(t, label) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), `ha-platform-${label}-`)));
  t.after(() => (process.env.KEEP_TEMP ? console.log(`kept: ${dir}`) : fs.rmSync(dir, { recursive: true, force: true })));
  return dir;
}

export function write(dir, files) {
  for (const [name, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), content);
  }
}

export function git(dir, ...args) {
  return execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.com', ...args], { cwd: dir, encoding: 'utf8' });
}

export function commit(dir, message) {
  git(dir, 'add', '-A');
  git(dir, 'commit', '-q', '--allow-empty', '-m', message);
}

export function script(dir, name, ...args) {
  const file = path.join(PLUGIN_ROOT, 'scripts', name);
  return execFileSync(name.endsWith('.mjs') ? process.execPath : 'bash', [file, ...args], { cwd: dir, encoding: 'utf8' });
}

/**
 * A committed git project. Anchored ones get the real scaffold; `feature` replaces its
 * example entry, and `index` adds a file index built from the project's own files.
 */
export function newProject(t, { files = {}, anchored = true, feature, index = false } = {}) {
  const dir = tempDir(t, 'project');
  git(dir, 'init', '-q');
  write(dir, files);
  if (anchored) script(dir, 'scaffold.sh', '--target', dir);
  if (feature) write(dir, { 'feature_list.json': JSON.stringify({ project: 'demo', features: [feature] }, null, 2) });
  commit(dir, 'start');
  if (index) {
    script(dir, 'index-builder.mjs', '--target', dir);
    commit(dir, 'index');
  }
  return dir;
}

export const activeFeature = {
  id: 'checkout', name: 'Checkout', description: 'Take a payment', status: 'in-progress',
  done_criteria: ['Card payments work'], evidence: null,
};
