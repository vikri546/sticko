import test from 'node:test';
import assert from 'node:assert/strict';
import {
  DEFAULT_WA_KEEP_ALIVE_MS,
  resolveKeepAliveIntervalMs,
  startNetworkKeepAlive,
} from '../lib/wa-connection.js';
import { formatLogLine, formatLogTime } from '../lib/logger.js';

test('formatLogTime and formatLogLine produce clean aligned [HH:MM:SS] level | message lines', () => {
  const fixedDate = new Date(2026, 11, 16, 9, 5, 7);
  assert.equal(formatLogTime(fixedDate), '09:05:07');
  assert.equal(
    formatLogLine('info', 'Server aktif di port 3100', { date: fixedDate, color: false }),
    '[09:05:07] info  | Server aktif di port 3100',
  );
  assert.equal(
    formatLogLine('warn', 'Koneksi terputus\nmenunggu pulih', { date: fixedDate, color: false }),
    '[09:05:07] warn  | Koneksi terputus menunggu pulih',
  );
  assert.equal(
    formatLogLine('error', 'Gagal memproses', { date: fixedDate, color: false }),
    '[09:05:07] error | Gagal memproses',
  );
  const colored = formatLogLine('info', 'OK', { date: fixedDate, color: true });
  assert.ok(colored.includes('\x1b[36m') && colored.includes('09:05:07') && colored.includes('OK'));
});

test('resolveKeepAliveIntervalMs clamps values safely and defaults to 15s', () => {
  assert.equal(resolveKeepAliveIntervalMs(undefined), DEFAULT_WA_KEEP_ALIVE_MS);
  assert.equal(resolveKeepAliveIntervalMs(''), 15_000);
  assert.equal(resolveKeepAliveIntervalMs('invalid'), 15_000);
  assert.equal(resolveKeepAliveIntervalMs('0'), 15_000);
  assert.equal(resolveKeepAliveIntervalMs('3000'), 10_000);
  assert.equal(resolveKeepAliveIntervalMs('18000'), 18_000);
  assert.equal(resolveKeepAliveIntervalMs('999999'), 60_000);
});

test('startNetworkKeepAlive probes network + tunnel URL and triggers recovery callback', async () => {
  const probedUrls = [];
  let online = true;
  let downEvents = 0;
  let recoveredEvents = 0;
  let cancelledBodies = 0;

  const heartbeat = startNetworkKeepAlive({
    intervalMs: 60_000,
    probeUrl: 'https://example.test/generate_204',
    getPublicUrl: () => 'https://demo-sticko.trycloudflare.com/',
    fetchImpl: async (url) => {
      probedUrls.push(url);
      if (!online) throw new Error('network unreachable');
      return {
        status: 204,
        body: {
          cancel: async () => {
            cancelledBodies += 1;
          },
        },
      };
    },
    onNetworkDown: () => {
      downEvents += 1;
    },
    onNetworkRecovered: () => {
      recoveredEvents += 1;
    },
  });

  try {
    // 1. Healthy cycle probes both connectivity endpoint and active tunnel /api/status
    const first = await heartbeat.tick();
    assert.equal(first.ok, true);
    assert.equal(first.tunnelOk, true);
    assert.equal(cancelledBodies, 2);
    assert.deepEqual(probedUrls, [
      'https://example.test/generate_204',
      'https://demo-sticko.trycloudflare.com/api/status',
    ]);

    // 2. Two consecutive failures mark offline (single transient failure does not flap)
    online = false;
    const fail1 = await heartbeat.tick();
    assert.equal(fail1.ok, false);
    assert.equal(downEvents, 0);

    const fail2 = await heartbeat.tick();
    assert.equal(fail2.ok, false);
    assert.equal(downEvents, 1);
    assert.equal(recoveredEvents, 0);

    // 3. Recovery fires once when connectivity returns
    online = true;
    const back = await heartbeat.tick();
    assert.equal(back.ok, true);
    assert.equal(recoveredEvents, 1);
  } finally {
    heartbeat.stop();
  }
});

test('startNetworkKeepAlive returns inert handle when intervalMs is 0', async () => {
  let calls = 0;
  const heartbeat = startNetworkKeepAlive({
    intervalMs: 0,
    fetchImpl: async () => {
      calls += 1;
      return { status: 204 };
    },
  });
  const res = await heartbeat.tick();
  assert.equal(res.skipped, true);
  assert.equal(calls, 0);
  heartbeat.stop();
});
