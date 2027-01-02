// The app's service worker (plans/client.md, "Service worker"): the app shell
// and Web Push.
//
// It keeps the static files of one build (the page, the bootstrap, the engine,
// the app, its assets) in a cache named after the build, so the app opens with
// no network or a bad one, and then paints from what the app itself saved
// (lib/src/cache). For that:
//
//   - It never sees API calls, event sockets, pairing or sign-in: only a GET of
//     this origin for a file listed in the build's manifest, or a page
//     navigation, is answered here; every other request goes to the network as
//     if no worker existed.
//   - A page navigation goes to the network first (so the proxy in front of the
//     Gateway can still send a signed-out user to its login page); only when
//     the network fails or is too slow, or it already has the page of another
//     build, is the cached page served. A redirect or an error page is never
//     stored, and no file but the one this build was made with.
//   - A new build installs next to the old one and never takes over by itself:
//     it waits until the old build's pages are closed, or until the user presses
//     Reload, which sends the message below and then reloads the page (no
//     clients.claim). So a page starts from the files of one build.
//
// It also shows the pushes the Gateway sends and opens what a clicked
// notification is about (see "Web Push" below). It never subscribes to push and
// never asks for the permission: without a subscription no push arrives.
//
// tool/generate_web_sw.py replaces the two placeholders below when the bundle
// is built; the build id differs for every build, so the browser sees a new
// worker file. Without them (flutter run) the worker does nothing and
// unregisters itself.
'use strict';

const BUILD = '__PIRC_BUILD__';
const MANIFEST = /* PIRC_MANIFEST */ null;

const CACHE_PREFIX = 'pirc-shell-';
const CACHE = CACHE_PREFIX + BUILD;
/** The page that is served for every navigation when the network is not there. */
const SHELL = 'index.html';
/** How long a navigation waits for the network before the cached page is used. */
const NAVIGATION_WAIT_MS = 3000;
/** What the worker never intercepts, and what is no window of the app: what the
 * Gateway and the proxy answer themselves, and the sandboxed page for agent
 * HTML. That page is framed with no origin, so no worker serves it; opened by
 * its address it must come from the network with its own headers, and never be
 * answered with the cached app. */
const NOT_OURS = ['api/', 'node/', '_pirc_auth', 'sandbox.html'];

const configured = MANIFEST !== null;

// Which CanvasKit the page loads here, as flutter.js chooses it.
const VARIANT =
  typeof Intl.v8BreakIterator !== 'undefined' && typeof Intl.Segmenter !== 'undefined'
    ? 'chromium'
    : 'other';
/** The files stored when the worker installs. */
const PRECACHE = configured ? [...MANIFEST.precache, ...MANIFEST.engine[VARIANT]] : [];
/** The files stored the first time they are asked for: the other CanvasKit too,
 * should a browser load it after all. */
const LAZY = configured
  ? [...MANIFEST.lazy, ...MANIFEST.engine[VARIANT === 'chromium' ? 'other' : 'chromium']]
  : [];

const scopeUrl = () => new URL(self.registration.scope);
/** A path of the build, relative to the scope, as a URL. */
const urlOf = (path) => new URL(path, scopeUrl()).href;
/** The path of `url` relative to the scope, or null when it is outside it. */
const relative = (url) => {
  const base = scopeUrl().pathname;
  return url.pathname.startsWith(base) ? url.pathname.slice(base.length) : null;
};

/** A real file of this origin, not a login redirect or an error page. */
const storable = (response) => response.ok && response.type === 'basic' && !response.redirected;

const isPage = (response) =>
  storable(response) && (response.headers.get('content-type') ?? '').includes('text/html');

/** Whether `response` holds the bytes of `path` as this build has them. */
async function ofThisBuild(path, response) {
  const bytes = await response.clone().arrayBuffer();
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return btoa(String.fromCharCode(...digest)) === MANIFEST.hashes[path];
}

/** Whether `response` may be stored as the file `path`: not a page in a file's
 * place (a sign-in page answered with 200), and not a file of another build. */
const isFile = async (path, response) =>
  storable(response) && !isPage(response) && (await ofThisBuild(path, response));

/** How many files are fetched at once while installing (a browser allows about six per host). */
const PRECACHE_PARALLEL = 6;

/** Copies the font slices an earlier build's cache holds: their names carry
 * their version, and fetching them again needs a network. */
async function keepFonts(cache) {
  const earlier = (await caches.keys()).filter(
    (key) => key.startsWith(CACHE_PREFIX) && key !== CACHE,
  );
  for (const key of earlier) {
    const from = await caches.open(key);
    for (const request of await from.keys()) {
      const path = relative(new URL(request.url));
      if (path === null || !path.startsWith('fonts/') || !LAZY.includes(path)) continue;
      const response = await from.match(request);
      // Without room for it, it is fetched again when it is asked for.
      if (response && (await isFile(path, response)))
        await cache.put(urlOf(path), response).catch(() => undefined);
    }
  }
}

/** Stores files loaded on demand that the page already has: it asks after a
 * first visit, when they were fetched before this worker was there. */
async function keep(paths) {
  const cache = await caches.open(CACHE);
  for (const path of Array.isArray(paths) ? paths : []) {
    if (!LAZY.includes(path) || (await cache.match(urlOf(path)))) continue;
    try {
      const response = await fetch(urlOf(path));
      if (await isFile(path, response)) await cache.put(urlOf(path), response);
    } catch {
      // Offline or full: it is fetched again when it is asked for.
    }
  }
}

async function precache() {
  const cache = await caches.open(CACHE);
  const queue = [...PRECACHE];
  const take = async () => {
    for (let path = queue.shift(); path !== undefined; path = queue.shift()) {
      const response = await fetch(new Request(urlOf(path), { cache: 'reload' }));
      // One bad file (signed out, a deploy in progress) fails the install, and
      // the build already running keeps its cache. A file of another build,
      // or a page in a file's place, is one.
      const fits =
        path === SHELL
          ? isPage(response) && (await ofThisBuild(path, response))
          : await isFile(path, response);
      if (!fits) throw new Error(`not cached: ${path}`);
      await cache.put(urlOf(path), response);
    }
  };
  await Promise.all(Array.from({ length: PRECACHE_PARALLEL }, take));
  await keepFonts(cache).catch(() => undefined);
}

self.addEventListener('install', (event) => {
  if (!configured) return;
  event.waitUntil(precache());
});

self.addEventListener('activate', (event) => {
  if (!configured) {
    event.waitUntil(self.registration.unregister());
    return;
  }
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(
        keys
          .filter(
            // Earlier builds' caches, and the old client's (`relay-*`).
            (key) => (key.startsWith(CACHE_PREFIX) && key !== CACHE) || key.startsWith('relay-'),
          )
          .map((key) => caches.delete(key)),
      ),
    ),
  );
});

// Reload (lib/src/updates/web_reload.dart) asks the build that waits to take
// over. Other open pages keep the code they have loaded; what they still ask for
// (an image, a font, a shader) comes from the new build. The page also tells the
// app's language, for the words of notifications.
self.addEventListener('message', (event) => {
  if (configured && event.data?.type === 'pirc:take-over') event.waitUntil(self.skipWaiting());
  if (configured && event.data?.type === 'pirc:keep') event.waitUntil(keep(event.data.paths));
  if (configured && event.data?.type === 'pirc:language')
    event.waitUntil(rememberLanguage(event.data.language));
});

/** The cached page, for a start with no network or during a deployment. */
const shell = () => caches.open(CACHE).then((cache) => cache.match(urlOf(SHELL)));

/** The network's answer to a navigation; the cached page where the answer is
 * the app's page of another build, whose program this worker does not have. */
async function sameBuild(response) {
  if (!isPage(response)) return response;
  const text = await response.clone().text();
  if (!text.includes('flutter_bootstrap.js') || (await ofThisBuild(SHELL, response)))
    return response;
  return (await shell()) ?? response;
}

async function navigate(request) {
  const network = fetch(request).then(sameBuild);
  // A late failure after the cached page was served is not an error to report.
  network.catch(() => undefined);
  let timer;
  const late = new Promise((resolve) => {
    timer = setTimeout(resolve, NAVIGATION_WAIT_MS, null);
  });
  try {
    const first = await Promise.race([network, late]);
    clearTimeout(timer);
    if (first) return first;
    // Slow: use the cached page unless the network answers while we look.
    const cached = await shell();
    return cached ?? (await network);
  } catch (error) {
    clearTimeout(timer);
    const cached = await shell();
    if (cached) return cached;
    throw error;
  }
}

async function file(request, path, lazy) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(urlOf(path), { ignoreSearch: true });
  if (hit) return hit;
  const response = await fetch(request);
  // What cannot be stored, or finds no room, is still the answer.
  if (lazy && (await isFile(path, response).catch(() => false)))
    await cache.put(urlOf(path), response.clone()).catch(() => undefined);
  return response;
}

self.addEventListener('fetch', (event) => {
  if (!configured) return;
  const { request } = event;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  const path = relative(url);
  if (path === null || NOT_OURS.some((prefix) => path.startsWith(prefix))) return;
  if (request.mode === 'navigate') {
    event.respondWith(navigate(request));
    return;
  }
  // A range request (media) is the network's business.
  if (request.headers.has('range')) return;
  const own = PRECACHE.includes(path);
  const lazy = LAZY.includes(path);
  if (own || lazy) event.respondWith(file(request, path, lazy));
});

// ---- Web Push ---------------------------------------------------------------
//
// The payloads are those of `payload_text` in crates/pirc-gateway/src/push.rs.
// What a push is about and what its click opens follow the Android app
// (`PushNote.kind` and `PushReceipt` there; fixtures/push-targets holds the
// shared table). A payload is not trusted: a field of another shape counts as
// missing, IDs are encoded, and a click only opens the app's own pages.

/** What the worker remembers between its starts: the app's language and the
 * questions answered elsewhere. Codes, IDs and times, never message text. Its
 * name does not start with `pirc-shell-`, so no new build deletes it. */
const MEMORY = 'pirc-push-v1';
const LANGUAGE_KEY = '__pirc_push__/language';
const ANSWERED_KEY = '__pirc_push__/answered/';
const ANSWERED_TTL_MS = 48 * 60 * 60 * 1000;
const ANSWERED_LIMIT = 500;
/** The longest ID a push is believed with. */
const MAX_ID = 512;
/** How long a window has to say which page it shows. */
const ASK_WAIT_MS = 1000;
/** The notification of a push with nothing to show, and how long it stays. */
const QUIET_TAG = 'pirc:background';
const QUIET_MS = 2000;
/** Its second line where the user sees it (WebKit). */
const QUIET_BODY = { en: 'Nothing new to show.', zh: '沒有新內容。' };

/** The Traditional Chinese words for `text: {key, args}` of a push
 * (crates/pirc-gateway/src/push/text.rs), as the Android app words them. A key
 * that is not here shows the English title and body as sent. */
const ZH_WORDS = {
  potApproval: { title: '{pot} 想使用模型' },
  potEffectApproval: { title: '{pot} 需要你核准' },
  potBudgetBlocked: { title: '{pot} 的預算已用完' },
  potBudgetNearly: { title: '{pot} 的預算快用完了' },
  potBudgetRequest: { title: '{pot} 申請更多預算' },
  potHandover: { title: '{pot} 提出交接' },
  potReplied: { title: '{pot} 回覆了' },
  potOpenedWork: { title: '{pot} 開了一項工作' },
  potNoticed: { title: '{pot} 注意到一件事' },
  filesNearly: { title: '檔案空間已使用 {percent}' },
  scheduleFinished: { title: '{schedule} 已完成' },
  scheduleFailed: { title: '{schedule} 失敗了' },
  scheduleMissed: { title: '{schedule} 已錯過' },
  scheduleWaiting: { title: '{schedule} 正在等你回覆' },
  calendarNow: { title: '事件提醒：{event}', body: '這個事件正在進行（{when} {timezone}）。' },
  calendarStarts: { title: '事件提醒：{event}', body: '這個事件將於 {when} 開始（{timezone}）。' },
  // The daily summary's title, and a title in its list with no key of its own.
  summary: { title: '{count} 則新動態' },
  asSent: { title: '{title}' },
  // The body of a confirmation with fixed words.
  confirmMemoryAdd: { body: '要新增使用者記憶嗎？' },
  confirmMemoryReplace: { body: '要修改使用者記憶嗎？' },
  confirmMemoryRemove: { body: '要移除使用者記憶嗎？' },
  confirmMemoryChange: { body: '要變更使用者記憶嗎？' },
  confirmEventCreate: { body: '要建立這個事件嗎？' },
  confirmEventUpdate: { body: '要儲存事件的變更嗎？' },
  confirmEventDelete: { body: '要刪除這個事件嗎？' },
  confirmEventReview: { body: '請檢查這項行事曆變更' },
  confirmScheduleCreate: { body: '要排定這個任務嗎？' },
  confirmScheduleChange: { body: '要變更排程「{schedule}」嗎？' },
  confirmScheduleDelete: { body: '要刪除排程「{schedule}」嗎？' },
  confirmGoalReplace: { body: '取代目標' },
  confirmGoalClear: { body: '清除目標' },
  confirmTodosClear: { body: '清除待辦' },
  confirmBrowserTakeOver: { body: '接手瀏覽器' },
  confirmClaudeCodeSession: { body: '要開始新的 Claude Code 工作階段嗎？' },
  confirmAntigravitySession: { body: '要開始新的 Antigravity 工作階段嗎？' },
};
/** The fixed English titles and bodies, and the two approval questions of the
 * agent (`pirc_protocol`), in Traditional Chinese. */
const ZH_FIXED = {
  'It needs your answer to go on.': '需要你的回答才能繼續。',
  'A budget limit is used up. Open the thread to review its limits.':
    '有一項預算上限已用完。開啟對話查看它的上限。',
  'A budget limit is nearly used up. Open the thread to review its limits.':
    '有一項預算上限快用完了。開啟對話查看它的上限。',
  'Open it to approve or deny.': '開啟來核准或拒絕。',
  'Open the thread to review it.': '開啟對話查看。',
  'Open it to review the model and the work it asks for.': '開啟查看它要用的模型和工作。',
  'Open the thread to see it.': '開啟對話來查看。',
  'Review the exact action it wants to take.': '查看它想做的確切動作。',
  'Open the thread to read it.': '開啟對話閱讀。',
  'A pot noticed something': '有個 pot 注意到一件事',
  'Open it to read what it noticed.': '開啟查看它注意到的內容。',
  'Allow it to run it now, or dismiss it.': '現在執行，或略過這次。',
  'The scheduled run needs your answer to go on.': '這次排程執行需要你的回答才能繼續。',
  'Scheduled run: open it to read the result.': '排程執行：開啟查看結果。',
  'An update was undone': '更新已復原',
  'pirc runs the version it had before. Open About and updates for details.':
    'pirc 目前執行更新前的版本。詳情請看「關於與更新」。',
  'Nothing is removed by itself. Delete files you no longer need, or allow more space.':
    '不會自動移除任何檔案。請刪除不再需要的檔案，或調高上限。',
  'pirc notifications work': 'pirc 通知正常運作',
  'Scheduled runs and anything waiting for you will show up here.':
    '排程執行和等你處理的事都會顯示在這裡。',
  'Auto mode: allow a potentially dangerous action?': '自動模式：要允許這個可能有風險的動作嗎？',
  'Read-only mode: allow this action?': '唯讀模式：要允許這個動作嗎？',
};
/** A question's title from its session's name, and the name a session has
 * before it gets one (`PLACEHOLDER_SESSION_NAME`). */
const ZH_WAITING = '{name} 正在等你回覆';
const ZH_UNTITLED = { 'New session': '新對話' };

const own = (table, key) => (Object.hasOwn(table, key) ? table[key] : undefined);
const object = (value) =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value : {};
const string = (value) => (typeof value === 'string' && value !== '' ? value : undefined);
const id = (value) => (string(value) && value.length <= MAX_ID ? value : undefined);
const clip = (value, length) => (value.length > length ? value.slice(0, length) : value);

/** `template` with its `{names}`, or undefined when one is missing. */
function fill(template, args) {
  let complete = true;
  const filled = template.replace(/\{(\w+)\}/g, (_, name) => {
    const value = own(args, name);
    if (typeof value === 'string' || Number.isSafeInteger(value)) return String(value);
    complete = false;
    return '';
  });
  return complete ? filled : undefined;
}

const hex = (value) =>
  Array.from(new TextEncoder().encode(value), (byte) => byte.toString(16).padStart(2, '0')).join(
    '',
  );

/** The Gateway's tag of a question (`interaction_tag`). */
const questionTag = (q) => `interaction:${hex(q.sessionId)}:${q.epoch}:${hex(q.interactionId)}`;

/** The exact question a push names, or null. A payload whose tag disagrees
 * with its IDs is not trusted. */
function questionOf(message) {
  const sessionId = id(message.sessionId);
  const interactionId = id(message.interactionId);
  const epoch = id(message.interactionEpoch);
  if (!sessionId || !interactionId || !/^\d{1,20}$/.test(epoch ?? '')) return null;
  const question = { sessionId, interactionId, epoch };
  return message.tag === questionTag(question) ? question : null;
}

/** What a push's notification opens, with the fields of the Android app's
 * `OpenTarget`; null for a question push the Gateway does not write. */
function openOf(message) {
  if (message.kind === 'interaction_created' || message.kind === 'interaction_answered') {
    const question = questionOf(message);
    return question && { type: 'question', ...question };
  }
  const target = object(message.target);
  if (id(target.approvalId)) return { type: 'approval', approvalId: target.approvalId };
  if (id(target.budgetRequestId))
    return { type: 'budget', budgetRequestId: target.budgetRequestId };
  if (id(target.effectApprovalId))
    return { type: 'effectApproval', effectApprovalId: target.effectApprovalId };
  if (id(target.activityNotificationId))
    return {
      type: 'activityNotification',
      activityNotificationId: target.activityNotificationId,
    };
  if (id(target.potId) && id(target.threadId))
    return { type: 'thread', potId: target.potId, threadId: target.threadId };
  if (message.tag === 'summary' || target.activity === true) return { type: 'activity' };
  if (message.tag === 'test') return { type: 'settings' };
  if (target.files === true) return { type: 'files' };
  if (target.calendar === true)
    return {
      type: 'calendar',
      ...(id(target.eventId) && { eventId: target.eventId }),
      ...(id(target.occurrenceStart) && { occurrenceStart: target.occurrenceStart }),
    };
  if (target.schedules === true)
    return id(target.scheduleId) && id(target.runId)
      ? { type: 'run', scheduleId: target.scheduleId, runId: target.runId, action: 'view' }
      : { type: 'schedules' };
  if (id(target.sessionId)) return { type: 'session', sessionId: target.sessionId };
  return { type: 'app' };
}

/** A query value as Dart's `Uri` writes it. */
const encode = (value) =>
  encodeURIComponent(value)
    .replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`)
    .replace(/%20/g, '+');

/** The app's page (a hash route) for an open target, as `NotificationOpen`
 * (lib/src/notifications/notification_open.dart) writes it; null when there is
 * none and the app just opens. */
function locationOf(open) {
  const page = (path, query) =>
    `${path}?${Object.entries(query)
      .map(([name, value]) => `${name}=${encode(value)}`)
      .join('&')}`;
  try {
    switch (open.type) {
      case 'question':
        return page('/notification', {
          session: open.sessionId,
          interaction: open.interactionId,
          epoch: open.epoch,
        });
      case 'session':
        return page('/work', { open: open.sessionId });
      case 'run':
        return page('/calendar', { open: `run:${open.runId}` });
      case 'schedules':
        return '/calendar';
      case 'calendar':
        return open.eventId && open.occurrenceStart
          ? page('/calendar', { open: `event:${open.eventId}:${open.occurrenceStart}` })
          : '/calendar';
      case 'approval':
        return page('/work', { approval: open.approvalId });
      case 'effectApproval':
        return page('/chat', { effectApproval: open.effectApprovalId });
      case 'budget':
        return page('/chat', { budget: open.budgetRequestId });
      case 'thread':
        return page('/chat', { open: open.threadId });
      case 'activityNotification':
        return page('/activity', { notification: open.activityNotificationId });
      case 'activity':
        return '/activity';
      case 'settings':
        return '/settings/notifications';
      case 'files':
        return '/settings/files';
      default:
        return null;
    }
  } catch {
    // An ID that is not valid text cannot be part of an address.
    return null;
  }
}

/** A title of the digest's list in Traditional Chinese, or undefined. */
function itemWords(item) {
  const key = string(object(item).key) ?? '';
  let args = object(object(item).args);
  // A session that waits reads like a schedule, and may have no name yet.
  if (key === 'scheduleWaiting')
    args = { schedule: own(ZH_UNTITLED, args.schedule) ?? args.schedule };
  if (key === 'asSent') return own(ZH_FIXED, args.title) ?? string(args.title);
  const words = own(ZH_WORDS, key)?.title;
  return words && fill(words, args);
}

/** The digest's list in Traditional Chinese; undefined unless every title of
 * it has words. */
function summaryBody(text) {
  if (!Array.isArray(text.items) || text.items.length === 0) return undefined;
  const items = text.items.map(itemWords);
  if (!items.every(string)) return undefined;
  return items.join(' · ') + (object(text.args).more === '1' ? ' …' : '');
}

/** The title and body to show: as sent, or in the app's language. */
function wordsOf(message, open, chinese) {
  const title = string(message.title) ?? '';
  const body = string(message.body) ?? '';
  if (!chinese) return { title: clip(title, 200), body: clip(body, 500) };
  const text = object(message.text);
  const args = object(text.args);
  const words = own(ZH_WORDS, string(text.key) ?? '') ?? {};
  let worded = words.title && fill(words.title, args);
  const name = string(message.sessionName);
  if (open.type === 'question' && name)
    worded = fill(ZH_WAITING, { name: own(ZH_UNTITLED, name) ?? name });
  let list;
  if (message.tag === 'summary') {
    worded = fill(ZH_WORDS.summary.title, object(object(message.target).summary));
    list = summaryBody(text);
  }
  return {
    title: clip(worded || (own(ZH_FIXED, title) ?? title), 200),
    body: clip(
      list || (words.body && fill(words.body, args)) || (own(ZH_FIXED, body) ?? body),
      500,
    ),
  };
}

async function rememberLanguage(language) {
  if (language !== 'en' && language !== 'zh-TW') return;
  const memory = await caches.open(MEMORY);
  await memory.put(urlOf(LANGUAGE_KEY), new Response(language));
}

async function speaksChinese() {
  const memory = await caches.open(MEMORY);
  const saved = await memory.match(urlOf(LANGUAGE_KEY));
  return saved !== undefined && (await saved.text()) === 'zh-TW';
}

const answeredKey = (q) => urlOf(ANSWERED_KEY + questionTag(q).replaceAll(':', '/'));

async function answeredAt(memory, key) {
  const saved = await memory.match(key);
  const at = saved ? Number(await saved.text()) : NaN;
  return Number.isFinite(at) ? at : 0;
}

/** Remembers that a question was answered, for a push that asks it arriving
 * later, and drops what is old or over the limit. */
async function rememberAnswered(question) {
  const memory = await caches.open(MEMORY);
  const now = Date.now();
  await memory.put(answeredKey(question), new Response(String(now)));
  const keys = (await memory.keys()).filter((key) => key.url.startsWith(urlOf(ANSWERED_KEY)));
  const records = await Promise.all(
    keys.map(async (key) => ({ key, at: await answeredAt(memory, key) })),
  );
  records.sort((a, b) => b.at - a.at);
  await Promise.all(
    records
      .filter((record, index) => index >= ANSWERED_LIMIT || now - record.at > ANSWERED_TTL_MS)
      .map((record) => memory.delete(record.key)),
  );
}

async function wasAnswered(question) {
  const memory = await caches.open(MEMORY);
  return Date.now() - (await answeredAt(memory, answeredKey(question))) <= ANSWERED_TTL_MS;
}

/** One question's pushes are handled one after the other: its answer may
 * arrive while the question is still being shown. */
const turns = new Map();
function inTurn(question, operation) {
  const key = questionTag(question);
  const turn = (turns.get(key) ?? Promise.resolve()).catch(() => undefined).then(operation);
  turns.set(key, turn);
  return turn.finally(() => {
    if (turns.get(key) === turn) turns.delete(key);
  });
}

/** The open windows of the app. */
async function appWindows() {
  const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  return all.filter((client) => {
    if (client.frameType === 'nested') return false;
    const path = relative(new URL(client.url));
    return path !== null && !NOT_OURS.some((prefix) => path.startsWith(prefix));
  });
}

/** The page a window shows now. Its `url` is the address it was opened at and
 * does not follow the app's hash routes, so the window is asked. */
function pageShownBy(client) {
  return new Promise((resolve) => {
    const channel = new MessageChannel();
    let timer;
    const done = (location) => {
      clearTimeout(timer);
      channel.port1.close();
      resolve(location);
    };
    timer = setTimeout(done, ASK_WAIT_MS, '');
    channel.port1.onmessage = (event) => done(string(event.data?.location) ?? '');
    client.postMessage({ type: 'pirc:where' }, [channel.port2]);
  });
}

/** The session whose conversation (or question) the page at `location` shows. */
function sessionShownAt(location) {
  try {
    const page = new URL(location, self.location.origin);
    if (page.pathname === '/work') return page.searchParams.get('open');
    if (page.pathname === '/notification') return page.searchParams.get('session');
  } catch {
    // Not an address.
  }
  return null;
}

/** Whether the user is looking at this session right now. */
async function onScreen(sessionId) {
  const watched = (await appWindows()).filter(
    (client) => client.focused && client.visibilityState === 'visible',
  );
  const pages = await Promise.all(watched.map(pageShownBy));
  return pages.some((page) => sessionShownAt(page) === sessionId);
}

const iconUrl = () => urlOf('icons/Icon-192.png');

/** Shows the notification of a push; false when it has no title to show. */
async function show(message, open) {
  const { title, body } = wordsOf(message, open, await speaksChinese());
  if (!title) return false;
  const tag = string(message.tag);
  // Sent during quiet hours, or an update: no sound, no vibration.
  const silent = message.silent === true;
  await self.registration.showNotification(title, {
    body,
    tag,
    renotify: tag !== undefined && !silent,
    silent,
    timestamp: Number.isSafeInteger(message.at) && message.at > 0 ? message.at : undefined,
    icon: iconUrl(),
    badge: iconUrl(),
    data: { open },
  });
  return true;
}

/** Handles one push; true when it showed a notification. */
async function notify(message) {
  // A refresh names no question, so none can be taken away; an open app reads
  // its questions from the Gateway's events.
  if (message.kind === 'interaction_refresh') return false;
  const open = openOf(message);
  if (!open) return false;
  if (message.kind === 'interaction_answered') {
    await inTurn(open, async () => {
      await rememberAnswered(open);
      const shown = await self.registration.getNotifications({ tag: questionTag(open) });
      for (const notification of shown) notification.close();
    });
    return false;
  }
  if (open.sessionId && (await onScreen(open.sessionId))) return false;
  if (message.kind !== 'interaction_created') return show(message, open);
  return inTurn(open, async () => !(await wasAnswered(open)) && show(message, open));
}

/** WebKit (Safari, and every browser on iPhone and iPad) counts a push after
 * which the worker showed no notification, whatever windows are open, and
 * takes the site's subscription away after the third: `maxSilentPushCount` in
 * WebKit's Source/WebKit/Shared/WebPushDaemonConstants.h, and "Safari doesn't
 * support invisible push notifications" in Apple's "Sending web push
 * notifications in web apps and browsers". Chromium also names AppleWebKit in
 * its user agent, but names itself too. */
function showsEveryPush() {
  const agent = self.navigator?.userAgent ?? '';
  return agent.includes('AppleWebKit/') && !/(Chrome|Chromium)\//.test(agent);
}

/** Chrome shows its own "updated in the background" notice for a push after
 * which no window of the app is visible and no notification of it is on screen.
 * So a push that showed nothing then shows a silent notification and takes it
 * away a moment later. Chrome looks once the push is handled, so the closing is
 * not part of handling it. WebKit ([showsEveryPush]) needs the notification for
 * every such push, and may stop the worker once the push is handled, so there
 * the closing is part of it. */
async function keepQuiet() {
  const always = showsEveryPush();
  if (!always) {
    if ((await appWindows()).some((client) => client.visibilityState === 'visible')) return;
    if ((await self.registration.getNotifications()).length > 0) return;
  }
  await self.registration.showNotification('pirc', {
    ...(always && { body: (await speaksChinese()) ? QUIET_BODY.zh : QUIET_BODY.en }),
    tag: QUIET_TAG,
    silent: true,
    icon: iconUrl(),
    badge: iconUrl(),
  });
  const takeAway = async () => {
    const quiet = await self.registration.getNotifications({ tag: QUIET_TAG });
    for (const notification of quiet) notification.close();
  };
  if (!always) {
    setTimeout(takeAway, QUIET_MS);
    return;
  }
  await new Promise((resolve) => setTimeout(resolve, QUIET_MS));
  await takeAway();
}

/** Handles a push; one that showed nothing is kept quiet. In WebKit so is one
 * that failed, which would be counted too. */
async function handle(message) {
  let shown;
  try {
    shown = await notify(message);
  } catch (error) {
    if (showsEveryPush()) await keepQuiet();
    throw error;
  }
  if (!shown) await keepQuiet();
}

self.addEventListener('push', (event) => {
  if (!configured) return;
  let message = {};
  try {
    message = object(event.data?.json());
  } catch {
    // Not JSON: nothing to show.
  }
  event.waitUntil(handle(message));
});

/** Shows what a clicked notification is about: in an open window of the app,
 * which is told the target, else in a new one. */
async function openTarget(open) {
  const location = locationOf(open);
  // A window on one of the two approval pages is left where it is.
  const windows = (await appWindows()).filter((client) => {
    const query = new URL(client.url).searchParams;
    return !query.has('pair') && !query.has('nativeManagement');
  });
  const client =
    windows.find((w) => w.focused) ??
    windows.find((w) => w.visibilityState === 'visible') ??
    windows[0];
  if (!client) {
    const address = location === null ? scopeUrl() : new URL(`#${location}`, scopeUrl());
    await self.clients.openWindow(address.href);
    return;
  }
  try {
    await client.focus();
  } catch {
    // The browser did not allow it; the window still goes to the target.
  }
  // Read by `NotificationOpen.parse` in the page.
  if (location !== null) client.postMessage({ type: 'pirc:open', target: JSON.stringify(open) });
}

self.addEventListener('notificationclick', (event) => {
  if (!configured) return;
  event.notification.close();
  event.waitUntil(openTarget(object(object(event.notification.data).open)));
});
