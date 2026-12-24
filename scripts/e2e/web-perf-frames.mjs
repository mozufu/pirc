/** What a DevTools trace of one measured window says about its frames
 * (web-perf.mjs). Pure functions, tested by scripts/test/web-perf.test.ts.
 *
 * Two different things are called "frame time", and both are reported:
 *
 *  - **work**: how long the page's main thread was busy producing a frame: the
 *    task that holds the app's animation-frame callback. The Flutter Web engine
 *    builds, lays out, paints and issues its CanvasKit drawing commands there.
 *    It does not hold what the GPU process then does with those commands
 *    (reported apart as `gpuPerFrame`), nor the compositor.
 *  - **interval**: the time between two animation frames, as a probe's
 *    `requestAnimationFrame` sees them. A frame that is perfect on a 60 Hz
 *    screen still takes 16.7 ms here; a late one shows as two or more periods.
 *
 * Neither shows the delay from a touch to the screen.
 */

export const LIMITS = [16.7, 33, 50];

const round = (value) => (value === undefined ? undefined : Math.round(value * 100) / 100);

/** count, mean, p50, p95, max and how many are over each of `LIMITS`, of
 * values in milliseconds. */
export function stats(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const at = (share) => sorted[Math.min(sorted.length - 1, Math.floor(share * sorted.length))];
  return {
    count: sorted.length,
    mean: sorted.length
      ? round(sorted.reduce((sum, value) => sum + value, 0) / sorted.length)
      : undefined,
    p50: round(at(0.5)),
    p95: round(at(0.95)),
    max: round(sorted.at(-1)),
    over: LIMITS.map((limit) => sorted.filter((value) => value > limit).length),
  };
}

export const intervals = (timestamps) =>
  timestamps.slice(1).map((value, index) => value - timestamps[index]);

/** How many intervals skipped a refresh of the screen: longer than one and a
 * half times the usual one. Unlike a fixed limit of one period, the clock's
 * jitter does not count. */
export function missed(values) {
  const usual = stats(values).p50;
  return values.filter((value) => value > usual * 1.5).length;
}

/** The name the measuring script gives its own frame probe, so that its frames
 * are not counted as the app's. */
export const PROBE_URL = 'pirc-perf-probe.js';

const contains = (outer, inner) =>
  inner.ts >= outer.ts && inner.ts + (inner.dur ?? 0) <= outer.ts + outer.dur;

/** What ran in a long task, for the report: the longest thing below it. */
function inside(task, events) {
  const children = events
    .filter((event) => event !== task && event.name !== 'RunTask' && contains(task, event))
    .sort((a, b) => b.dur - a.dur);
  const named = children.find((event) => event.name === 'FunctionCall') ?? children[0];
  const gc = children.find((event) => /^(Major|Minor)GC$/.test(event.name));
  const parts = [];
  if (named) {
    const data = named.args?.data;
    parts.push(
      data?.url
        ? `${named.name} ${data.url.split('/').at(-1)}:${data.functionName || data.lineNumber}`
        : named.name,
    );
  }
  if (gc && gc !== named) parts.push(`${gc.name} ${round(gc.dur / 1000)} ms`);
  return parts.join(', ') || 'no traced child';
}

/** The frames of the window between the performance marks `begin` and `end`,
 * which the page set. Times in the trace are microseconds; the answer is in
 * milliseconds. Undefined when the marks are missing. */
export function analyzeTrace(events, { begin, end }) {
  const first = events.find((event) => event.name === begin);
  const last = events.find((event) => event.name === end);
  if (!first || !last) return undefined;
  const inWindow = (event) => event.ts >= first.ts && event.ts <= last.ts;
  const thread = events.filter(
    (event) => event.pid === first.pid && event.tid === first.tid && event.ph === 'X',
  );
  const tasks = thread
    .filter((event) => event.name === 'RunTask' && inWindow(event))
    .sort((a, b) => a.ts - b.ts);
  const frames = thread.filter((event) => event.name === 'FireAnimationFrame' && inWindow(event));
  const appCalls = thread.filter(
    (event) =>
      event.name === 'FunctionCall' &&
      inWindow(event) &&
      event.args?.data?.url &&
      !event.args.data.url.includes(PROBE_URL),
  );
  const appFrames = frames.filter((frame) => appCalls.some((call) => contains(frame, call)));
  const frameTasks = tasks.filter((task) => appFrames.some((frame) => contains(task, frame)));
  const gpu = events.filter(
    (event) => event.name === 'GPUTask' && event.ph === 'X' && event.dur >= 0 && inWindow(event),
  );
  // Font files the page asked for, from the network or its worker: each one the
  // engine registers lays all text out again.
  const fonts = events
    .filter(
      (event) =>
        event.name === 'ResourceSendRequest' &&
        event.pid === first.pid &&
        inWindow(event) &&
        /\/fonts\//.test(event.args?.data?.url ?? ''),
    )
    .map((event) => event.args.data.url.replace(/^.*\/fonts\//, ''));
  const gpuTotal = gpu.reduce((sum, event) => sum + event.dur, 0) / 1000;
  const dropped = events.filter(
    (event) =>
      event.name === 'PipelineReporter' &&
      event.ph === 'b' &&
      event.pid === first.pid &&
      inWindow(event) &&
      event.args?.frame_reporter?.state === 'STATE_DROPPED',
  ).length;
  const long = tasks
    .filter((task) => task.dur > LIMITS[0] * 1000)
    .sort((a, b) => b.dur - a.dur)
    .map((task) => ({
      ms: round(task.dur / 1000),
      at: round((task.ts - first.ts) / 1000),
      frame: frameTasks.includes(task),
      what: inside(task, thread),
    }));
  return {
    windowMs: round((last.ts - first.ts) / 1000),
    work: frameTasks.map((task) => task.dur / 1000),
    longestTask: round(Math.max(0, ...tasks.map((task) => task.dur)) / 1000),
    longTasks: long.slice(0, 8),
    longTaskCounts: LIMITS.map((limit) => long.filter((task) => task.ms > limit).length),
    gpuPerFrame: frameTasks.length ? round(gpuTotal / frameTasks.length) : undefined,
    dropped,
    fonts,
  };
}

/** The owner's pass line (plans/roadmap.md, owner answer 11): "average at most
 * 16 ms per frame, with no frame over 50 ms". It does not say what a frame's
 * time is, so it is applied both ways, and the two are never merged:
 *
 *  - `work`: the mean work of the app's frames is at most 16 ms, and no
 *    main-thread task of the window, a frame's or not, is over 50 ms;
 *  - `interval`: the mean interval is at most 16 ms, and none is over 50 ms.
 *    A 60 Hz screen cannot pass this one: its period is 16.7 ms.
 */
export function passLine({ work, interval, longestTask }) {
  return {
    work: work.count > 0 && work.mean <= 16 && work.max <= 50 && longestTask <= 50,
    interval: interval.count > 0 && interval.mean <= 16 && interval.max <= 50,
  };
}

const median = (values) => {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = sorted.length >> 1;
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
};

/** The median and the range of one number over the repeats. */
export function spread(values) {
  const known = values.filter((value) => value !== undefined);
  if (known.length === 0) return undefined;
  return {
    median: round(median(known)),
    min: round(Math.min(...known)),
    max: round(Math.max(...known)),
  };
}
