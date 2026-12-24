// The numbers of the Web performance run (scripts/e2e/web-perf.mjs): what counts
// as a frame of the app in a DevTools trace, and how the pass line is applied.
import { describe, expect, it } from 'bun:test';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const frames = await import(path.join(here, '../e2e/web-perf-frames.mjs'));

const PAGE = { pid: 1, tid: 2 };
const MARKS = { begin: 'pirc-perf-begin', end: 'pirc-perf-end' };
/** A complete event of the page's main thread; times in milliseconds. */
const event = (name: string, ts: number, dur: number, args = {}) => ({
  ...PAGE,
  ph: 'X',
  name,
  ts: ts * 1000,
  dur: dur * 1000,
  args,
});
const mark = (name: string, ts: number) => ({ ...PAGE, ph: 'I', name, ts: ts * 1000 });
/** A task that runs one animation-frame callback of the script at `url`. */
const frame = (ts: number, dur: number, url: string) => [
  event('RunTask', ts, dur),
  event('FireAnimationFrame', ts, dur),
  event('FunctionCall', ts, dur, { data: { url, functionName: 'draw' } }),
];

const APP = 'http://127.0.0.1/main.dart.js';

describe('a trace of one window', () => {
  const events = [
    mark(MARKS.begin, 0),
    ...frame(10, 8, APP),
    ...frame(20, 0.1, frames.PROBE_URL),
    ...frame(30, 60, APP),
    // A slow task that is no frame of the app.
    event('RunTask', 100, 40),
    event('MajorGC', 101, 35),
    // Outside the window.
    ...frame(500, 90, APP),
    event('GPUTask', 12, 4),
    { ...PAGE, ph: 'b', name: 'GPUTask', ts: 14_000 },
    {
      ...PAGE,
      ph: 'b',
      name: 'ResourceSendRequest',
      ts: 1_000,
      args: { data: { url: 'http://127.0.0.1/fonts/a/b.110.woff2' } },
    },
    event('ResourceSendRequest', 40, 0, { data: { url: 'http://127.0.0.1/fonts/a/c.woff2' } }),
    mark(MARKS.end, 200),
  ];
  const trace = frames.analyzeTrace(events, MARKS);

  it("counts the app's frames, not the probe's", () => {
    expect(trace.work).toEqual([8, 60]);
    expect(trace.gpuPerFrame).toBe(2);
  });

  it('counts every long task and says what ran in it', () => {
    expect(trace.longestTask).toBe(60);
    expect(trace.longTaskCounts).toEqual([2, 2, 1]);
    expect(trace.longTasks[1]).toMatchObject({ ms: 40, frame: false, what: 'MajorGC' });
  });

  it('lists the fonts fetched in the window', () => {
    expect(trace.fonts).toEqual(['a/b.110.woff2', 'a/c.woff2']);
  });

  it('is undefined without its marks', () => {
    expect(frames.analyzeTrace([], MARKS)).toBeUndefined();
  });
});

describe('the statistics', () => {
  it('reports the count over each limit', () => {
    const stats = frames.stats([16.6, 16.7, 16.8, 33.4, 51]);
    expect(stats).toMatchObject({ count: 5, p50: 16.8, max: 51, over: [3, 2, 1] });
  });

  it('counts a skipped refresh, not the jitter of the clock', () => {
    expect(frames.missed([16.6, 16.7, 16.8, 16.7, 33.4, 50])).toBe(2);
    expect(frames.intervals([0, 16, 50])).toEqual([16, 34]);
  });

  it('gives the median and the range of the repeats', () => {
    expect(frames.spread([3, undefined, 1, 2])).toEqual({ median: 2, min: 1, max: 3 });
    expect(frames.spread([])).toBeUndefined();
  });
});

describe("the owner's pass line", () => {
  const window = (work: number[], interval: number[], longestTask: number) => ({
    work: frames.stats(work),
    interval: frames.stats(interval),
    longestTask,
  });

  it('keeps the two readings apart', () => {
    // Perfect on a 60 Hz screen: little work, one period between frames.
    expect(frames.passLine(window([4, 6], [16.7, 16.7], 6))).toEqual({
      work: true,
      interval: false,
    });
    expect(frames.passLine(window([4, 6], [8.3, 8.4], 6))).toEqual({ work: true, interval: true });
  });

  it('fails a window with any task over 50 ms', () => {
    expect(frames.passLine(window([4], [8.3], 51)).work).toBe(false);
    expect(frames.passLine(window([4], [8.3, 58], 6)).interval).toBe(false);
  });
});
