/** The synthetic conversations of the Web performance run (web-perf.mjs): a
 * Work session and a pot's direct thread, each of 40 or more messages with
 * code blocks, tables, lists and Chinese and English text, created through the
 * real API with the fake model. Nothing here is real user data.
 */
import { PROXY_SECRET, sleep, startStack, until } from './lib.mjs';

/** Turns of each conversation: a turn is the user's message and the answer. */
export const TURNS = 22;
/** The last words of each seeded conversation: the first usable screen shows them. */
export const WORK_MARKER = 'seed-end-work';
export const CHAT_MARKER = 'seed-end-chat';

const CHINESE = [
  '這一段整理目前的進度：閘道器已經接受設定，節點回報健康狀態，下一步是確認部署腳本。',
  '請注意，資料庫備份需要在更新前完成，否則回復流程會缺少最近的紀錄。',
  '我檢查了排程任務，發現週末的摘要通知沒有送出，原因是時區設定寫成了固定偏移。',
  '畫面在窄螢幕上會把長標題折成兩行，按鈕仍然可以點選，沒有遮住輸入框。',
  '這個函式遇到空清單時應該直接回傳，而不是繼續計算平均值。',
  '為了避免重複送出，客戶端在收到確認之前會保留草稿，並顯示傳送中的狀態。',
  '鍵盤彈出時，對話清單保持原本的閱讀位置；收起後不會跳回底部。',
  '測試涵蓋繁體中文與英文介面，也包含表格、程式碼區塊和清單的排版。',
];
const ENGLISH = [
  'The build finished and every check passed on the first attempt.',
  'I moved the retry loop behind the queue so that a slow node cannot stall the others.',
  'Nothing in the public API changed; older clients keep working as before.',
  'The cache key now includes the locale, which explains the stale headings we saw.',
  'Scrolling stays anchored to the row you are reading while new output arrives.',
];

const CODE = [
  [
    'rust',
    `pub fn average(values: &[u64]) -> Option<u64> {
    if values.is_empty() {
        return None; // 空清單
    }
    Some(values.iter().sum::<u64>() / values.len() as u64)
}`,
  ],
  [
    'dart',
    `Future<void> refresh(Ref ref) async {
  final sessions = await ref.read(apiProvider).sessions();
  for (final session in sessions.where((s) => s.unread)) {
    ref.read(inboxProvider.notifier).add(session.id);
  }
}`,
  ],
  [
    'bash',
    `set -euo pipefail
for node in debian mac; do
  ssh "$node" 'systemctl --user restart pirc-node'
done`,
  ],
  [
    'json',
    `{ "provider": "fake", "model": "fake-model", "thinking": "low", "contextWindow": 100000 }`,
  ],
];

const table = (n) => `| 項目 | 狀態 | Owner | 耗時 (ms) |
| --- | :---: | --- | ---: |
| 建置 bundle | 完成 | ci | ${1200 + n} |
| 資料庫遷移 | 略過 | gateway | 0 |
| Smoke test | 通過 | node-${n % 3} | ${340 + n * 7} |
| 通知推送 | 待確認 | owner | ${80 + n} |
| Rollback drill | pending | ops | ${900 - n} |`;

const pick = (list, n) => list[n % list.length];

/** One answer in Markdown, varied by `n`. A long answer is folded in the
 * conversation, so its code block or table comes first, where it shows. */
export function answer(n) {
  const [language, code] = pick(CODE, n);
  const parts = [`## 第 ${n + 1} 則：Status report ${n + 1}`];
  if (n % 2 === 0) parts.push('```' + language + '\n' + code + '\n```');
  if (n % 3 === 0) parts.push(table(n));
  parts.push(
    pick(CHINESE, n) + pick(CHINESE, n + 3),
    `${pick(ENGLISH, n)} See \`crates/pirc-gateway\` and **step ${n + 1}**.`,
  );
  parts.push(
    [`- ${pick(CHINESE, n + 1)}`, `- ${pick(ENGLISH, n + 2)}`, `- 編號 ${n * 13}：待確認`].join(
      '\n',
    ),
  );
  return parts.join('\n\n');
}

/** The last answer: short, so it is not folded and its marker is on screen. */
const lastAnswer = (marker) => `最後一則 last answer: ${marker}`;

export const question = (n) =>
  n % 2 === 0
    ? `請幫我檢查第 ${n + 1} 項：${pick(CHINESE, n + 5)}`
    : `Can you check item ${n + 1}? ${pick(ENGLISH, n)}`;

/** The reply of a streamed turn, cut into the chunks the fake model sends. */
export function streamChunks(n) {
  const text = [answer(2 * n), answer(2 * n + 3)].join('\n\n');
  const chunks = [];
  for (let at = 0; at < text.length; at += 24) chunks.push(text.slice(at, at + 24));
  return chunks;
}

const POT = {
  profile: { name: 'Perf pot', avatarColor: 1, personality: 'Calm.' },
  work: { intro: 'Checks', description: 'Checks things.', responsibilities: [] },
  permissions: {
    reach: 'answer',
    observe: [],
    dm: { send: 'off', receive: 'off' },
    workLocations: [],
    maxConcurrentWorks: 1,
    budgetMoneyMonthMicros: 1_000_000,
    budgetTokensDay: 1_000_000,
  },
  models: { main: { provider: 'fake', model: 'fake-model' }, thinking: 'low' },
};

async function ok(client, method, route, json) {
  const reply = await client.call(method, route, json === undefined ? {} : { json });
  if (reply.status < 200 || reply.status > 299)
    throw new Error(`${method} ${route}: ${reply.status} ${reply.text}`);
  return reply.json;
}

/** A Gateway with a directory node (Work) and a chat node (pots). */
export async function startPerfStack({ root, bins, llm }) {
  return startStack({
    root,
    bins,
    llm,
    proxySecret: PROXY_SECRET,
    nodes: [
      { id: 'test', kind: 'directory' },
      { id: 'chat', kind: 'chat' },
    ],
  });
}

const CLIENT = 'web-perf';
const sessionRoute = (id) => `/api/sessions/${encodeURIComponent(id)}`;
const snapshot = (client, id) => ok(client, 'GET', `${sessionRoute(id)}/snapshot`);

const answered = (snap, count) =>
  snap.history.length >= count && snap.run?.status === 'succeeded' && !snap.partialMessage;

/** Wait until the session has answered and no run is left. */
export const sessionIdle = (client, sessionId) =>
  until(
    async () => {
      const snap = await snapshot(client, sessionId);
      return snap.run?.status === 'succeeded' && !snap.partialMessage;
    },
    'the streamed reply to be stored',
    60000,
  );

/** Send `message` to the session; the fake model answers with `reply`. Answers
 * with a function that waits until the answer is stored. */
async function prompt({ client, llm }, sessionId, message, reply) {
  const base = sessionRoute(sessionId);
  const before = (await snapshot(client, sessionId)).history.length;
  const { lease } = await ok(client, 'POST', `${base}/control/acquire`, { clientId: CLIENT });
  const snap = await snapshot(client, sessionId);
  llm.push(reply);
  await ok(client, 'POST', `${base}/commands`, {
    commandId: `${CLIENT}-${Date.now()}-${before}`,
    clientId: CLIENT,
    generation: lease.generation,
    expectedBinding: snap.session.binding,
    payload: { type: 'prompt', message },
  });
  return async () => {
    await until(
      async () => answered(await snapshot(client, sessionId), before + 2),
      'the answer of the session',
      60000,
    );
    await ok(client, 'POST', `${base}/control/release`, {
      clientId: CLIENT,
      generation: lease.generation,
    });
  };
}

export async function seedWork(stack) {
  const { client, llm } = stack;
  const operationId = 'web-perf-seed';
  const submission = `/api/conversation-submissions/${operationId}`;
  const prepared = await ok(client, 'POST', '/api/conversation-submissions/prepare', {
    operationId,
    submission: { workspaceId: 'test:test', message: question(0), attachments: [] },
  });
  const sessionId = prepared.preparation.sessionId;
  await ok(client, 'POST', `${submission}/accept`);
  await ok(client, 'POST', `${submission}/materialize`);
  const base = sessionRoute(sessionId);
  const { lease } = await ok(client, 'POST', `${base}/control/acquire`, { clientId: CLIENT });
  llm.push({ text: answer(0) });
  await ok(client, 'POST', `${submission}/dispatch`, {
    clientId: CLIENT,
    generation: lease.generation,
  });
  await until(
    async () => answered(await snapshot(client, sessionId), 2),
    'the first answer',
    60000,
  );
  await ok(client, 'POST', `${base}/control/release`, {
    clientId: CLIENT,
    generation: lease.generation,
  });
  for (let n = 1; n < TURNS; n++) {
    const last = n === TURNS - 1;
    const done = await prompt(stack, sessionId, question(n), {
      text: last ? lastAnswer(WORK_MARKER) : answer(n),
    });
    await done();
  }
  const messages = (await snapshot(client, sessionId)).history.length;
  return { sessionId, messages };
}

export async function seedChat({ client, llm }) {
  const { pot } = await ok(client, 'POST', '/api/pots', POT);
  const { thread } = await ok(client, 'GET', `/api/pots/${pot.id}/thread`);
  const route = `/api/threads/${thread.id}/messages`;
  let messages = 0;
  for (let n = 0; n < TURNS; n++) {
    const last = n === TURNS - 1;
    llm.push({ text: last ? lastAnswer(CHAT_MARKER) : answer(n) });
    await ok(client, 'POST', route, { body: question(n) });
    await until(
      async () => {
        messages = (await ok(client, 'GET', route)).messages.length;
        return messages >= 2 * (n + 1);
      },
      `answer ${n + 1} of the pot`,
      60000,
    );
  }
  // Let the pot finish its turns before anything is measured.
  await sleep(500);
  return { potId: pot.id, threadId: thread.id, messages };
}
