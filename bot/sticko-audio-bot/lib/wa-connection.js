import { DisconnectReason } from '@whiskeysockets/baileys';

const VERSION_CACHE_TTL_MS = 6 * 60 * 60 * 1000; // 6 hours
const MAX_BACKOFF_MS = 30_000;

function isValidWaVersion(v) {
  return (
    Array.isArray(v) &&
    v.length === 3 &&
    v.every((n) => typeof n === 'number' && Number.isFinite(n) && n >= 0)
  );
}

/**
 * Resolves the freshest WhatsApp Web client version with strict timeouts so
 * flaky Termux mobile networks never silently fall back to a stale bundled
 * version (which triggers immediate 405 / 408 disconnects).
 */
export async function resolveWhatsAppWebVersion({
  fetchWaWeb,
  fetchBaileys,
  timeoutMs = 8000,
  forceRefresh = false,
  now = () => Date.now(),
  cache = null,
} = {}) {
  const currentNow = now();
  if (
    !forceRefresh &&
    cache?.version &&
    isValidWaVersion(cache.version) &&
    currentNow - (cache.fetchedAt || 0) < VERSION_CACHE_TTL_MS
  ) {
    return { version: cache.version, source: cache.source || 'cache', isLatest: true };
  }

  let fallbackVersion = null;

  // 1. Prefer live web.whatsapp.com/sw.js revision (always matches production WA Web)
  if (typeof fetchWaWeb === 'function') {
    try {
      const res = await fetchWaWeb({ timeout: timeoutMs });
      if (isValidWaVersion(res?.version)) {
        fallbackVersion = res.version;
        if (res.isLatest) {
          if (cache) {
            cache.version = res.version;
            cache.source = 'wa-web';
            cache.fetchedAt = currentNow;
          }
          return { version: res.version, source: 'wa-web', isLatest: true };
        }
      }
    } catch (_) {}
  }

  // 2. Fallback to Baileys GitHub JSON feed
  if (typeof fetchBaileys === 'function') {
    try {
      const res = await fetchBaileys({ timeout: timeoutMs });
      if (isValidWaVersion(res?.version)) {
        fallbackVersion = res.version;
        if (res.isLatest) {
          if (cache) {
            cache.version = res.version;
            cache.source = 'baileys-github';
            cache.fetchedAt = currentNow;
          }
          return { version: res.version, source: 'baileys-github', isLatest: true };
        }
      }
    } catch (_) {}
  }

  // 3. Last known cached live version before bundled fallback
  if (cache?.version && isValidWaVersion(cache.version)) {
    return { version: cache.version, source: 'stale-cache', isLatest: false };
  }

  return {
    version: fallbackVersion || [2, 3000, 1056685290],
    source: 'fallback',
    isLatest: false,
  };
}

export function computeReconnectDelayMs(attempt, baseMs = 2000) {
  const safeAttempt = Math.max(1, Number(attempt) || 1);
  const raw = baseMs * Math.pow(2, Math.min(safeAttempt - 1, 4));
  return Math.min(raw, MAX_BACKOFF_MS);
}

/**
 * Classifies a Baileys `connection === 'close'` event into an actionable decision
 * (whether to reconnect, backoff delay, whether to refresh WA Web version, and clear user hints).
 */
export function classifyDisconnect(
  lastDisconnect,
  { attempt = 1, isRegistered = false } = {},
) {
  const err = lastDisconnect?.error;
  const rawCode =
    err?.output?.statusCode ??
    err?.statusCode ??
    err?.data?.statusCode ??
    undefined;
  const statusCode = typeof rawCode === 'number' ? rawCode : Number(rawCode) || undefined;
  const errorMessage = String(
    err?.output?.payload?.message ||
      err?.message ||
      err?.data?.reason ||
      '',
  ).trim();

  if (statusCode === DisconnectReason.restartRequired) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Restart socket diperlukan (normal setelah pairing/sinkronisasi)',
      shouldReconnect: true,
      delayMs: 1000,
      forceVersionRefresh: false,
      hint: null,
    };
  }

  if (statusCode === DisconnectReason.loggedOut) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Sesi keluar / perangkat tertaut dihapus dari WhatsApp (401)',
      shouldReconnect: false,
      delayMs: 0,
      forceVersionRefresh: false,
      hint: 'Jalankan `npm run reset-auth && bash start-termux.sh` untuk meminta Pairing Code baru.',
    };
  }

  if (statusCode === DisconnectReason.forbidden) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Akses ditolak oleh server WhatsApp (403)',
      shouldReconnect: false,
      delayMs: 0,
      forceVersionRefresh: false,
      hint: 'Periksa kondisi akun WhatsApp bot, lalu tautkan ulang via `npm run reset-auth && bash start-termux.sh`.',
    };
  }

  if (statusCode === DisconnectReason.connectionReplaced) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Konflik sesi — ada proses bot lain yang memakai nomor/sesi ini (440)',
      shouldReconnect: false,
      delayMs: 0,
      forceVersionRefresh: false,
      hint: 'Tutup sesi Termux lain yang masih berjalan agar tidak saling menendang, lalu jalankan `bash start-termux.sh`.',
    };
  }

  if (statusCode === DisconnectReason.multideviceMismatch) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Ketidakcocokan sesi Multi-Device (411)',
      shouldReconnect: false,
      delayMs: 0,
      forceVersionRefresh: false,
      hint: 'Jalankan `npm run reset-auth && bash start-termux.sh` untuk menautkan ulang perangkat.',
    };
  }

  if (statusCode === DisconnectReason.badSession) {
    const canRetry = attempt <= 2;
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'File sesi lokal rusak / Bad Session (500)',
      shouldReconnect: canRetry,
      delayMs: canRetry ? computeReconnectDelayMs(attempt, 3000) : 0,
      forceVersionRefresh: true,
      hint: canRetry
        ? 'Mencoba memulihkan koneksi...'
        : 'Sesi tetap rusak. Jalankan `npm run reset-auth && bash start-termux.sh` untuk Pairing Code baru.',
    };
  }

  if (statusCode === 405) {
    const stopLoop = !isRegistered && attempt >= 4;
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Handshake ditolak server WhatsApp (405 — versi WA Web/sesi tidak valid)',
      shouldReconnect: !stopLoop,
      delayMs: stopLoop ? 0 : computeReconnectDelayMs(attempt, 3000),
      forceVersionRefresh: true,
      hint: stopLoop
        ? 'Handshake 405 berulang saat pairing. Jalankan `npm run reset-auth && bash start-termux.sh` dan pastikan internet stabil.'
        : 'Memperbarui versi WhatsApp Web terbaru sebelum menyambung ulang...',
    };
  }

  if (statusCode === DisconnectReason.connectionClosed) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Koneksi WebSocket ditutup server (428)',
      shouldReconnect: true,
      delayMs: computeReconnectDelayMs(attempt, 2000),
      forceVersionRefresh: attempt >= 2,
      hint: null,
    };
  }

  if (statusCode === DisconnectReason.timedOut) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Timeout jaringan / ping terputus (408)',
      shouldReconnect: true,
      delayMs: computeReconnectDelayMs(attempt, 2500),
      forceVersionRefresh: attempt >= 3,
      hint: 'Pastikan koneksi internet stabil dan Termux tidak dibatasi penghemat baterai Android.',
    };
  }

  if (statusCode === DisconnectReason.unavailableService) {
    return {
      statusCode,
      errorMessage,
      reasonLabel: 'Layanan WhatsApp sedang sibuk sementara (503)',
      shouldReconnect: true,
      delayMs: computeReconnectDelayMs(attempt, 4000),
      forceVersionRefresh: false,
      hint: null,
    };
  }

  return {
    statusCode,
    errorMessage,
    reasonLabel: 'Gangguan jaringan / koneksi terputus sementara',
    shouldReconnect: true,
    delayMs: computeReconnectDelayMs(attempt, 2500),
    forceVersionRefresh: attempt >= 2,
    hint: null,
  };
}

export const DEFAULT_WA_KEEP_ALIVE_MS = 15_000;
export const DEFAULT_NETWORK_PING_MS = 45_000;
export const DEFAULT_KEEP_ALIVE_PROBE_URL = 'https://connectivitycheck.gstatic.com/generate_204';

export function resolveKeepAliveIntervalMs(
  raw,
  fallback = DEFAULT_WA_KEEP_ALIVE_MS,
  { minMs = 10_000, maxMs = 60_000 } = {},
) {
  if (raw === undefined || raw === null || String(raw).trim() === '') return fallback;
  const parsed = Number(raw);
  if (!Number.isFinite(parsed) || parsed <= 0) return fallback;
  return Math.min(maxMs, Math.max(minMs, Math.round(parsed)));
}

/**
 * Lightweight periodic network + Cloudflare Tunnel heartbeat.
 * Keeps Android Wi-Fi radio and router NAT entries warm during screen-off sleep
 * and triggers fast WhatsApp socket recovery as soon as connectivity returns.
 */
export function startNetworkKeepAlive({
  intervalMs = DEFAULT_NETWORK_PING_MS,
  probeUrl = DEFAULT_KEEP_ALIVE_PROBE_URL,
  timeoutMs = 5000,
  fetchImpl = globalThis.fetch,
  getPublicUrl = null,
  onNetworkDown = null,
  onNetworkRecovered = null,
} = {}) {
  if (!Number.isFinite(intervalMs) || intervalMs <= 0 || typeof fetchImpl !== 'function') {
    return { stop() {}, tick: async () => ({ ok: true, skipped: true }) };
  }

  let stopped = false;
  let running = false;
  let consecutiveFailures = 0;
  let wasOffline = false;

  async function probe(url) {
    const controller = typeof AbortController === 'function' ? new AbortController() : null;
    const timer = controller ? setTimeout(() => controller.abort(), timeoutMs) : null;
    timer?.unref?.();
    try {
      const res = await fetchImpl(url, {
        method: 'GET',
        cache: 'no-store',
        signal: controller?.signal,
      });
      res?.body?.cancel?.().catch?.(() => {});
      return Boolean(res && res.status >= 200 && res.status < 500);
    } catch (_) {
      return false;
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  async function tick() {
    if (stopped || running) return { ok: true, skipped: true };
    running = true;
    try {
      const netOk = await probe(probeUrl);
      if (stopped) return { ok: netOk, tunnelOk: null, consecutiveFailures };
      let tunnelOk = null;
      const publicUrl =
        typeof getPublicUrl === 'function' ? String(getPublicUrl() || '').trim() : '';
      if (netOk && /^https?:\/\//i.test(publicUrl)) {
        const statusUrl = `${publicUrl.replace(/\/+$/, '')}/api/status`;
        tunnelOk = await probe(statusUrl);
      }
      if (stopped) return { ok: netOk, tunnelOk, consecutiveFailures };

      if (netOk) {
        const recovered = wasOffline;
        consecutiveFailures = 0;
        wasOffline = false;
        if (recovered && typeof onNetworkRecovered === 'function') {
          try {
            onNetworkRecovered({ tunnelOk });
          } catch (_) {}
        }
      } else {
        consecutiveFailures += 1;
        if (!wasOffline && consecutiveFailures >= 2) {
          wasOffline = true;
          if (typeof onNetworkDown === 'function') {
            try {
              onNetworkDown({ consecutiveFailures });
            } catch (_) {}
          }
        }
      }

      return { ok: netOk, tunnelOk, consecutiveFailures };
    } finally {
      running = false;
    }
  }

  const timer = setInterval(() => {
    tick().catch(() => {});
  }, intervalMs);
  if (typeof timer.unref === 'function') {
    timer.unref();
  }

  return {
    tick,
    stop() {
      stopped = true;
      clearInterval(timer);
    },
  };
}
