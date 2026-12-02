// Exercise the real Gateway/Node browser stream with a loopback-only fixture.
// This runs as the VM test driver user; Chromium runs as the real Node service.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { on, once } from 'node:events';
import { readFileSync, readdirSync } from 'node:fs';
import { createServer } from 'node:http';
import { setTimeout as delay } from 'node:timers/promises';

const origin = 'http://127.0.0.1:38600';
const workspace = 'vm:fixture';
const operationId = 'browser-sandbox-smoke';
const clientId = 'vm-browser';
const downloadFile = 'pirc-vm-download-fixture.txt';

export function chromeRoles(cmdline) {
  // Chromium's zygote can set a space-separated process title in /proc.
  const args = cmdline.split(/[\s\0]+/);
  return {
    browser:
      args.includes('--remote-debugging-pipe') && !args.some((arg) => arg.startsWith('--type=')),
    renderer: args.includes('--type=renderer'),
    disabled: args.includes('--no-sandbox'),
  };
}

function assertSandbox() {
  const unit = (property) =>
    execFileSync('systemctl', ['show', '-p', property, '--value', 'pirc-node'], {
      encoding: 'utf8',
    }).trim();
  const nodePid = Number(unit('MainPID'));
  assert(nodePid > 1, 'Node service has no main process');
  const group = unit('ControlGroup');
  assert(group.endsWith('/pirc-node.service'), `Unexpected Node cgroup: ${group}`);
  const readProc = (pid, file) => readFileSync(`/proc/${pid}/${file}`, 'utf8');
  const pids = readdirSync('/proc').filter((entry) => /^\d+$/.test(entry));
  const processes = pids.flatMap((pid) => {
    try {
      const cgroups = readProc(pid, 'cgroup').split('\n');
      if (!cgroups.some((entry) => entry === `0::${group}` || entry.startsWith(`0::${group}/`))) {
        return [];
      }
      return [
        {
          pid,
          role: chromeRoles(readProc(pid, 'cmdline')),
          status: readProc(pid, 'status'),
        },
      ];
    } catch (error) {
      if (error.code === 'ENOENT' || error.code === 'ESRCH') return [];
      throw error;
    }
  });
  const field = (process, key) => {
    const line = process?.status.split('\n').find((line) => line.startsWith(`${key}:`));
    assert(line, `Missing ${key} for PID ${process?.pid}`);
    return line
      .slice(key.length + 1)
      .trim()
      .split(/\s+/);
  };
  const parents = processes.filter(({ role }) => role.browser);
  assert.equal(parents.length, 1, 'Expected one Chromium parent in the Node cgroup');
  const [parent] = parents;
  assert(!parent.role.disabled);
  const node = processes.find(({ pid }) => Number(pid) === nodePid);
  const [uid] = field(node, 'Uid');
  assert.notEqual(uid, '0', 'Node service must not run as root');
  const renderers = processes.filter(({ role }) => role.renderer);
  assert(
    renderers.length > 0,
    `Expected live Chromium renderers in the Node cgroup; found ${processes
      .map((process) => `${process.pid}:${field(process, 'Name')[0]}`)
      .join(', ')}`,
  );
  for (const process of [node, parent, ...renderers]) {
    assert.equal(field(process, 'NoNewPrivs')[0], '1', `PID ${process.pid}`);
    assert.equal(field(process, 'Uid')[0], uid, `PID ${process.pid}`);
  }
  for (const renderer of renderers) {
    assert(field(renderer, 'NSpid').length > field(parent, 'NSpid').length, `PID ${renderer.pid}`);
    assert.equal(field(renderer, 'Seccomp')[0], '2', `PID ${renderer.pid}`);
    assert(
      Number(field(renderer, 'Seccomp_filters')[0]) > Number(field(parent, 'Seccomp_filters')[0]),
      `PID ${renderer.pid} has no added seccomp filter`,
    );
  }
  for (const root of [
    '/var/lib/pirc',
    '/srv/pirc-fixture',
    `/proc/${nodePid}/root/tmp`,
    `/proc/${nodePid}/root/var/tmp`,
  ]) {
    assert(
      !readdirSync(root, { recursive: true }).some((name) => name.includes(downloadFile)),
      `Synthetic download was written under ${root}`,
    );
  }
  return `NixOS Node service: ${renderers.length} renderers with PID and seccomp isolation`;
}

export async function smoke(verify) {
  const secret = process.env.PIRC_TEST_PROXY_SECRET;
  assert(secret, 'Set the synthetic VM proxy secret');
  const headers = {
    origin,
    'x-pirc-user': 'fixture@example.test',
    'x-pirc-client': 'nixos-smoke/2',
    'x-pirc-proxy-secret': secret,
  };
  async function api(path, method = 'GET', body) {
    const response = await fetch(`${origin}${path}`, {
      method,
      headers: { ...headers, 'x-pirc-request': '1', 'content-type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(15000),
    });
    const text = await response.text();
    assert(response.ok, `${method} ${path}: ${response.status} ${text}`);
    return JSON.parse(text);
  }

  const fixturePath = '/fixture';
  let downloadRequests = 0;
  const server = createServer((request, response) => {
    switch (request.url) {
      case fixturePath:
        response.setHeader('content-type', 'text/html');
        response.end(`<!doctype html><meta charset=utf-8>
          <title>Fixture not rendered</title>
          <style>
            @keyframes paint { to { background: #eef; } }
            body { animation: paint 2s alternate 4; }
          </style>
          <a style="display:block;width:200px;height:100px" href="/download">Synthetic download</a>
          <script>document.title = 'Renderer fixture';</script>`);
        break;
      case '/download':
        response.setHeader('content-type', 'text/plain');
        response.setHeader('content-disposition', `attachment; filename="${downloadFile}"`);
        response.end('synthetic fixture', () => downloadRequests++);
        break;
      case '/after':
        response.setHeader('content-type', 'text/html');
        response.end('<!doctype html><title>After download</title>');
        break;
      default:
        response.writeHead(404).end();
    }
  });
  server.listen(0, '127.0.0.1');
  let socket;
  try {
    await once(server, 'listening');
    const site = `http://localhost:${server.address().port}`;
    const joinDeadline = Date.now() + 30000;
    while (!(await api('/api/workspaces')).workspaces.some(({ id }) => id === workspace)) {
      assert(Date.now() < joinDeadline, 'Node did not register the fixture workspace');
      await delay(200);
    }

    // Match the conformance helper's stopped first send: create a writable
    // session without dispatching any work to a model.
    const { preparation } = await api('/api/conversation-submissions/prepare', 'POST', {
      operationId,
      submission: { workspaceId: workspace, message: 'Synthetic fixture', attachments: [] },
    });
    const draft = `/api/conversation-submissions/${operationId}`;
    const session = `/api/sessions/${preparation.sessionId}`;
    await api(`${draft}/accept`, 'POST');
    const { preparation: materialized } = await api(`${draft}/materialize`, 'POST');
    assert.equal(materialized.state, 'ready');
    const { lease } = await api(`${session}/control/acquire`, 'POST', { clientId });
    const control = { clientId, generation: lease.generation };
    await api(`${session}/commands`, 'POST', {
      ...control,
      commandId: `${operationId}-stop`,
      payload: { type: 'stop' },
    });
    await api(`${draft}/dispatch`, 'POST', control);

    socket = new WebSocket(`${origin.replace('http:', 'ws:')}${session}/browser/stream`, {
      headers,
    });
    const inbox = on(socket, 'message', { signal: AbortSignal.timeout(45000), close: ['close'] });
    async function receive(label, predicate) {
      for (;;) {
        const { value, done } = await inbox.next();
        assert(!done, `Browser stream closed while waiting for ${label}`);
        const frame = JSON.parse(value[0].data);
        assert.notEqual(frame.type, 'error', JSON.stringify(frame));
        if (predicate(frame)) return frame;
      }
    }
    const send = (type, data = {}) => socket.send(JSON.stringify({ type, ...data, ...control }));
    try {
      await receive('initial state', (frame) => frame.type === 'state');
      send('takeover');
      await receive('user control', (frame) => frame.state?.mode === 'user');
      send('navigate', { url: `${site}${fixturePath}` });
      await receive('rendered page title', (frame) => frame.state?.title === 'Renderer fixture');
      const jpeg = await receive('screencast frame', (frame) => frame.type === 'frame');
      assert.equal(jpeg.width, 1280);
      assert.equal(jpeg.height, 800);
      assert.equal(Buffer.from(jpeg.data, 'base64').subarray(0, 2).toString('hex'), 'ffd8');
      for (const action of ['down', 'up']) {
        send('mouse', { action, x: 24, y: 24, button: 'left', clickCount: 1 });
      }
      const downloadDeadline = Date.now() + 5000;
      while (downloadRequests === 0) {
        assert(Date.now() < downloadDeadline, 'Browser did not request the synthetic download');
        await delay(50);
      }
      send('navigate', { url: `${site}/after` });
      await receive(
        'browser still usable after download',
        (frame) => frame.state?.title === 'After download',
      );
      return await verify();
    } finally {
      await inbox.return();
    }
  } finally {
    socket?.close();
    server.close();
    server.closeAllConnections();
  }
}

if (import.meta.main) {
  const summary = await smoke(assertSandbox);
  await new Promise((resolve) => process.stdout.write(`${summary}\n`, resolve));
  // The relay may keep the socket alive until the guest shuts down. All
  // assertions and local cleanup have finished; don't wait for its peer.
  process.exit(0);
}
