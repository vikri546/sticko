import './lib/env.js';
import dns from 'node:dns';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import pino from 'pino';
import makeWASocket, {
  fetchLatestBaileysVersion,
  fetchLatestWaWebVersion,
  jidDecode,
  jidNormalizedUser,
  makeCacheableSignalKeyStore,
  proto,
  useMultiFileAuthState,
} from '@whiskeysockets/baileys';
import {
  cleanupDir,
  convertToOpusBuffer,
  createTempWorkDir,
  MAX_AUDIO_STICKER_DURATION_SECONDS,
} from './lib/media.js';
import {
  createMediaSender,
  ensureBaileysBadRequestGuards,
  ensureSoundStickerProtoPatch,
  normalizeGroupMetadataForSend,
} from './lib/wa-media.js';
import {
  classifyDisconnect,
  computeReconnectDelayMs,
  DEFAULT_NETWORK_PING_MS,
  resolveKeepAliveIntervalMs,
  resolveWhatsAppWebVersion,
  startNetworkKeepAlive,
} from './lib/wa-connection.js';
import { sysLog } from './lib/logger.js';
import { createCommandRouter } from './commands/index.js';

// Prefer IPv4 on Android Termux / mobile carrier networks where IPv6 routing often drops WebSockets
try {
  dns.setDefaultResultOrder?.('ipv4first');
} catch (_) {}

// Suppress noisy internal Signal Protocol ratchet rotation dumps from `libsignal`
// (which write directly to global console.info/warn, bypassing pino's silent logger).
// Real errors remain visible; set DEBUG_SIGNAL=1 to inspect raw libsignal output.
if (process.env.DEBUG_SIGNAL !== '1') {
  const LIBSIGNAL_NOISE_PATTERNS = [
    'Closing session:',
    'Closing open session',
    'Closing stale open session',
    'Opening session:',
    'Removing old closed session:',
    'Decrypted message with closed session.',
    'Session already closed',
    'Session already open',
    'Migrating session to:',
  ];
  const isLibsignalNoise = (firstArg) =>
    typeof firstArg === 'string' &&
    LIBSIGNAL_NOISE_PATTERNS.some((prefix) => firstArg.includes(prefix));

  const origInfo = console.info.bind(console);
  const origWarn = console.warn.bind(console);
  const origLog = console.log.bind(console);

  console.info = (...args) => {
    if (isLibsignalNoise(args[0])) return;
    origInfo(...args);
  };
  console.warn = (...args) => {
    if (isLibsignalNoise(args[0])) return;
    origWarn(...args);
  };
  console.log = (...args) => {
    if (isLibsignalNoise(args[0])) return;
    origLog(...args);
  };

  // libsignal dumps full stack traces via console.error on every "Bad MAC" decrypt failure.
  // Baileys already recovers via retry receipts, and healBrokenSession prints a one-line notice.
  const origError = console.error.bind(console);
  console.error = (...args) => {
    const first = args[0];
    if (
      typeof first === 'string' &&
      (first.startsWith('Failed to decrypt message with any known session') ||
        first.startsWith('Session error:'))
    ) {
      return;
    }
    origError(...args);
  };
}

ensureSoundStickerProtoPatch();
ensureBaileysBadRequestGuards();

const PORT = Number(process.env.PORT || 3100);
const API_KEY = (process.env.STICKO_BOT_API_KEY || '').trim();
const AUTH_DIR = process.env.STICKO_AUTH_DIR || path.resolve('./auth_session');
const PID_FILE = path.resolve('./.bot.pid');
const PUBLIC_URL_FILE = path.resolve('./.public_url.txt');
const WA_KEEP_ALIVE_MS = resolveKeepAliveIntervalMs(process.env.WA_KEEP_ALIVE_MS);
const NETWORK_PING_MS =
  String(process.env.KEEP_ALIVE_PING_MS ?? '').trim() === '0'
    ? 0
    : resolveKeepAliveIntervalMs(process.env.KEEP_ALIVE_PING_MS, DEFAULT_NETWORK_PING_MS, {
        minMs: 15_000,
        maxMs: 300_000,
      });
const MAX_BODY_BYTES = 25 * 1024 * 1024; // 25 MB batch limit
const BOT_STARTED_AT = Date.now();
let networkKeepAlive = null;

function readCurrentPublicUrl() {
  try {
    if (!fs.existsSync(PUBLIC_URL_FILE)) return '';
    return fs.readFileSync(PUBLIC_URL_FILE, 'utf8').split(/\r?\n/)[0].trim();
  } catch (_) {
    return '';
  }
}

try {
  fs.writeFileSync(PID_FILE, `${process.pid}\n`);
} catch (_) {}

function cleanupPidFile() {
  try {
    if (fs.existsSync(PID_FILE) && fs.readFileSync(PID_FILE, 'utf8').trim() === String(process.pid)) {
      fs.rmSync(PID_FILE, { force: true });
    }
  } catch (_) {}
}
function shutdownGracefully() {
  networkKeepAlive?.stop();
  cleanupPidFile();
  process.exit(0);
}
process.on('exit', cleanupPidFile);
process.on('SIGINT', shutdownGracefully);
process.on('SIGTERM', shutdownGracefully);

// Lightweight TTL CacheStore compatible with Baileys `msgRetryCounterCache` & `cachedGroupMetadata`
function createMemoryCacheStore(ttlMs = 10 * 60 * 1000, maxEntries = 500) {
  const map = new Map();
  return {
    get(key) {
      const entry = map.get(key);
      if (!entry) return undefined;
      if (Date.now() > entry.expiresAt) {
        map.delete(key);
        return undefined;
      }
      return entry.value;
    },
    set(key, value, customTtlMs = ttlMs) {
      if (map.size >= maxEntries) {
        const oldestKey = map.keys().next().value;
        if (oldestKey !== undefined) map.delete(oldestKey);
      }
      map.set(key, { value, expiresAt: Date.now() + customTtlMs });
    },
    del(key) {
      map.delete(key);
    },
    flushAll() {
      map.clear();
    },
  };
}

// Keep retry counters & recently sent messages outside socket lifecycle so Baileys can cleanly
// fulfill E2EE retry receipts ("Waiting for this message" fix) across session rotations & reconnects.
const msgRetryCounterCache = createMemoryCacheStore(15 * 60 * 1000, 1000);
const groupMetadataCache = createMemoryCacheStore(5 * 60 * 1000, 200);
const userDevicesCache = createMemoryCacheStore(5 * 60 * 1000, 1000);
const sentMessageStore = new Map();
const sentMessageById = new Map();
const lidToPnMap = new Map();
const pnToLidMap = new Map();
const lidPreferredForPn = new Map();
let lastRetryTimestamp = 0;
const MAX_STORED_MESSAGES = 250;

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// Baileys 6.7.24 bug workaround (`messages-send.js:412`):
// `authState.creds?.me?.lid.split(':')[0]` expects `me.lid` to contain `:device` (e.g. `236271033172081:1@lid`).
function formatMeLidWithDevice(rawLid, meId) {
  if (!rawLid || typeof rawLid !== 'string') return null;
  const lidUser = rawLid.split('@')[0]?.split(':')[0]?.trim();
  if (!lidUser) return null;
  const myDevice = (meId && jidDecode(meId)?.device) || 1;
  return `${lidUser}:${myDevice}@lid`;
}

function normalizePhoneDigits(rawPhone) {
  let digits = String(rawPhone || '').replace(/\D/g, '');
  if (!digits) return '';
  if (digits.startsWith('08')) {
    digits = '62' + digits.slice(1);
  } else if (digits.startsWith('8')) {
    digits = '62' + digits;
  }
  if (digits.length < 8 || digits.length > 16) return '';
  return digits;
}

function normalizePhoneToJid(rawPhone) {
  const digits = normalizePhoneDigits(rawPhone);
  return digits ? `${digits}@s.whatsapp.net` : null;
}

function normalizeToPnJid(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed.endsWith('@lid') || trimmed.endsWith('@g.us')) return null;
  if (trimmed.includes('@s.whatsapp.net')) {
    return jidNormalizedUser(trimmed);
  }
  const digits = normalizePhoneDigits(trimmed);
  return digits ? `${digits}@s.whatsapp.net` : null;
}

function recordLidMapping(lid, pn) {
  if (!lid || !pn) return;
  const normLid = String(lid).includes('@lid') ? jidNormalizedUser(String(lid)) : null;
  const normPn = normalizeToPnJid(String(pn));
  if (normLid && normPn) {
    lidToPnMap.set(normLid, normPn);
    pnToLidMap.set(normPn, normLid);
  }
}

async function purgeSessionsForUsers(userIds) {
  if (!activeSocket?.authState?.keys || !userIds?.length) return;
  const targetSet = new Set(userIds.filter(Boolean));
  if (targetSet.size === 0) return;
  try {
    const files = await fs.promises.readdir(AUTH_DIR).catch(() => []);
    const sessionIds = files
      .filter((f) => f.startsWith('session-') && f.endsWith('.json'))
      .map((f) => f.slice('session-'.length, -'.json'.length))
      .filter((id) => targetSet.has(id.split('.')[0]));
    if (sessionIds.length > 0) {
      await activeSocket.authState.keys.set({
        session: Object.fromEntries(sessionIds.map((id) => [id, null])),
      });
    }
  } catch (_) {}
}

function rememberSentMessage(jid, id, message) {
  if (!id || !message) return;
  const normJid = jid ? jidNormalizedUser(jid) : '';
  const compositeKey = `${normJid}:${id}`;
  if (sentMessageStore.size >= MAX_STORED_MESSAGES) {
    const oldestKey = sentMessageStore.keys().next().value;
    if (oldestKey !== undefined) sentMessageStore.delete(oldestKey);
  }
  if (sentMessageById.size >= MAX_STORED_MESSAGES) {
    const oldestId = sentMessageById.keys().next().value;
    if (oldestId !== undefined) sentMessageById.delete(oldestId);
  }
  sentMessageStore.set(compositeKey, message);
  sentMessageById.set(id, message);
}

function getStoredMessage(key) {
  if (!key?.id) return undefined;
  lastRetryTimestamp = Date.now();
  const rawSender = key.participant || key.remoteJid || '';
  const normJid = key.remoteJid ? jidNormalizedUser(key.remoteJid) : '';
  const found = sentMessageStore.get(`${normJid}:${key.id}`) || sentMessageById.get(key.id);

  if (normJid.endsWith('@lid')) {
    const pairedPn = lidToPnMap.get(normJid);
    if (pairedPn) {
      lidPreferredForPn.set(pairedPn, normJid);
      const pnUser = pairedPn.split('@')[0];
      purgeSessionsForUsers([pnUser]).catch(() => {});
    }
  }

  sysLog.info(
    `Retry dekripsi WA diminta (id=${key.id}, dari=${rawSender.split('@')[0] || 'peer'}): ${found ? 'pesan dikirim ulang' : 'tidak ada di cache'}`,
  );
  return found;
}

const logger = pino({ level: process.env.LOG_LEVEL || 'silent' });
let activeSocket = null;
let activeSaveCreds = null;
let isWaConnected = false;
let isStartingSocket = false;
let allowAutoReconnect = true;
let reconnectTimer = null;
let reconnectAttempts = 0;
let forceVersionRefreshNext = false;
let lastDisconnectInfo = null;
const waVersionCache = {};
let connectedBotNumber = null;
let cachedPairingPhone = normalizePhoneDigits(process.env.PAIRING_PHONE || '');
let pairingRequestedForCurrentSocket = false;
let botActionSeq = 0;
let lastBotAction = null;

function recordBotAction(type, summary) {
  botActionSeq += 1;
  lastBotAction = {
    id: botActionSeq,
    type: String(type || 'activity'),
    summary: String(summary || ''),
    at: new Date().toISOString(),
  };
}

function extractLeadingBangCommand(msg) {
  const m = msg?.message;
  if (!m) return null;
  const raw =
    m.conversation ||
    m.extendedTextMessage?.text ||
    m.imageMessage?.caption ||
    m.videoMessage?.caption ||
    m.ephemeralMessage?.message?.conversation ||
    m.ephemeralMessage?.message?.extendedTextMessage?.text ||
    m.viewOnceMessage?.message?.imageMessage?.caption ||
    m.viewOnceMessage?.message?.videoMessage?.caption ||
    '';
  const match = String(raw).trim().match(/^![a-z0-9_-]+/i);
  return match ? match[0].toLowerCase() : null;
}

function scheduleReconnect(delayMs, { forceRefresh = false } = {}) {
  if (forceRefresh) {
    forceVersionRefreshNext = true;
  }
  if (reconnectTimer) return;
  const safeDelay = Math.max(500, Number(delayMs) || 2000);
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    startWhatsAppBot().catch((err) => {
      reconnectAttempts += 1;
      const retryDelay = computeReconnectDelayMs(reconnectAttempts, 3000);
      sysLog.error(
        `Gagal menyambung ulang WhatsApp (${err?.message || err}); coba lagi dalam ${(retryDelay / 1000).toFixed(1)}s`,
      );
      scheduleReconnect(retryDelay, { forceRefresh: true });
    });
  }, safeDelay);
}

async function getNormalizedGroupMetadata(sock, jid) {
  if (!jid || !jid.endsWith('@g.us')) return undefined;
  const cached = groupMetadataCache.get(jid);
  if (cached) return cached;
  if (!sock || typeof sock.groupMetadata !== 'function') return undefined;
  const raw = await sock.groupMetadata(jid);
  const normalized = normalizeGroupMetadataForSend(raw, {
    recordMapping: recordLidMapping,
    lidToPnMap,
    pnToLidMap,
  });
  if (normalized) {
    groupMetadataCache.set(jid, normalized);
  }
  return normalized;
}

const mediaSender = createMediaSender({
  rememberSentMessage,
  resolveFallbackJid: (jid, sock) => {
    const norm = jidNormalizedUser(jid);
    if (norm.endsWith('@lid')) {
      return lidToPnMap.get(norm) || null;
    }
    if (norm.endsWith('@s.whatsapp.net') && (sock || activeSocket)?.authState?.creds?.me?.lid) {
      return pnToLidMap.get(norm) || null;
    }
    return null;
  },
  onBadRequest: async ({ sock, jid, nextJid, stage }) => {
    const targetSock = sock || activeSocket;
    if (stage === 'switch-jid') {
      if (jid?.endsWith('@lid') && nextJid?.endsWith('@s.whatsapp.net')) {
        lidPreferredForPn.delete(jidNormalizedUser(nextJid));
      }
      if (nextJid?.endsWith('@lid') && !targetSock?.authState?.creds?.me?.lid && activeSaveCreds) {
        await ensureBotOwnLid(targetSock, activeSaveCreds);
      }
      return true;
    }
    if (stage === 'retry-same-jid') {
      if (jid?.endsWith('@g.us')) {
        groupMetadataCache.del(jid);
        return true;
      }
      if (jid?.endsWith('@lid') && !targetSock?.authState?.creds?.me?.lid && activeSaveCreds) {
        await ensureBotOwnLid(targetSock, activeSaveCreds);
      }
      const targetUser = jidDecode(jid)?.user;
      if (targetUser && !userDevicesCache.get(targetUser)) {
        userDevicesCache.set(targetUser, [], 2 * 60 * 1000);
        return true;
      }
      const meUser = jidDecode(targetSock?.authState?.creds?.me?.id)?.user;
      if (meUser && !userDevicesCache.get(meUser)) {
        userDevicesCache.set(meUser, [], 2 * 60 * 1000);
        return true;
      }
      return false;
    }
    return false;
  },
});
const commandRouter = createCommandRouter({
  sender: mediaSender,
  logger,
  startedAt: BOT_STARTED_AT,
  getBotStatus: () => ({
    connected: isWaConnected,
    botNumber: connectedBotNumber,
  }),
});

// Lightweight per-number rate guard (prevents accidental spam loops on centralized bot)
const recentSendTimestamps = new Map();
function checkRateLimit(jid) {
  const now = Date.now();
  const history = (recentSendTimestamps.get(jid) || []).filter((t) => now - t < 60_000);
  if (history.length >= 35) {
    return false;
  }
  history.push(now);
  recentSendTimestamps.set(jid, history);
  return true;
}

function askQuestion(query) {
  if (!process.stdin.isTTY) return Promise.resolve('');
  const rl = readline.createInterface({
    input: process.stdin,
    output: process.stdout,
  });
  return new Promise((resolve) => {
    rl.question(query, (ans) => {
      rl.close();
      resolve(ans);
    });
  });
}

async function resolvePairingPhoneInteractive() {
  while (!cachedPairingPhone) {
    const input = await askQuestion(
      '\nNomor WhatsApp bot (08xxx / 628xxx): ',
    );
    const normalized = normalizePhoneDigits(input);
    if (normalized) {
      cachedPairingPhone = normalized;
      break;
    }
    if (!process.stdin.isTTY) {
      sysLog.error(
        'Set variabel PAIRING_PHONE=628xxxxxxxxxx karena terminal tidak interaktif',
      );
      break;
    }
    sysLog.warn('Nomor tidak valid; gunakan format 08xxx atau 628xxx');
  }
  return cachedPairingPhone;
}

// Auto-heal "Bad MAC" / "No matching sessions" for 1-on-1 contacts (never resets groups or bot-self)
const decryptFailures = new Map();
const lastHealAt = new Map();

async function healBrokenSession(sock, msg) {
  const reason = String(msg?.messageStubParameters?.[0] || '');
  if (!/Bad MAC|No matching sessions|No session/i.test(reason)) return;

  const key = msg.key || {};
  const remoteJid = String(key.remoteJid || '');
  if (!remoteJid || remoteJid === 'status@broadcast' || remoteJid.endsWith('@g.us') || key.fromMe) {
    return;
  }

  const meUser = sock.authState?.creds?.me?.id?.split(':')[0]?.split('@')[0] || '';
  const meLidUser = sock.authState?.creds?.me?.lid?.split(':')[0]?.split('@')[0] || '';

  if (remoteJid.endsWith('@lid') && !key.senderPn && !lidToPnMap.has(jidNormalizedUser(remoteJid))) {
    return;
  }

  const users = new Set(
    [key.remoteJid, key.participant, key.senderPn, key.senderLid, key.participantPn, key.participantLid]
      .filter((j) => typeof j === 'string' && j.includes('@') && !j.endsWith('@g.us'))
      .map((j) => j.split('@')[0].split(':')[0])
      .filter((u) => Boolean(u) && u !== meUser && u !== meLidUser),
  );
  if (users.size === 0) return;

  const mainUser = [...users][0];
  const now = Date.now();
  const recent = (decryptFailures.get(mainUser) || []).filter((t) => now - t < 5 * 60_000);
  recent.push(now);
  decryptFailures.set(mainUser, recent);

  if (recent.length < 2 || now - (lastHealAt.get(mainUser) || 0) < 2 * 60_000) {
    return;
  }
  lastHealAt.set(mainUser, now);
  decryptFailures.delete(mainUser);

  const files = await fs.promises.readdir(AUTH_DIR).catch(() => []);
  const sessionIds = files
    .filter((f) => f.startsWith('session-') && f.endsWith('.json'))
    .map((f) => f.slice('session-'.length, -'.json'.length))
    .filter((id) => users.has(id.split('.')[0]));
  if (sessionIds.length === 0) return;

  await sock.authState.keys.set({
    session: Object.fromEntries(sessionIds.map((id) => [id, null])),
  });
  sysLog.info(`Sesi enkripsi kontak ${mainUser} direset (${sessionIds.length} file)`);
}

function resolveReplyJid(msg) {
  const key = msg?.key || {};
  const remoteJid = key.remoteJid || '';
  const candidates = [key.senderPn, key.remoteJidAlt, key.participantPn];

  for (const cand of candidates) {
    if (remoteJid.endsWith('@lid')) {
      recordLidMapping(remoteJid, cand);
    }
    if (key.senderLid) {
      recordLidMapping(key.senderLid, cand);
    }
  }
  if (remoteJid.endsWith('@s.whatsapp.net') && key.senderLid) {
    recordLidMapping(key.senderLid, remoteJid);
  }

  if (remoteJid.endsWith('@lid')) {
    const normLid = jidNormalizedUser(remoteJid);
    for (const cand of candidates) {
      const pnJid = normalizeToPnJid(cand);
      if (pnJid) {
        if (lidPreferredForPn.get(pnJid) && activeSocket?.authState?.creds?.me?.lid) {
          return normLid;
        }
        return pnJid;
      }
    }
    const cachedPn = lidToPnMap.get(normLid);
    if (cachedPn) {
      if (lidPreferredForPn.get(cachedPn) && activeSocket?.authState?.creds?.me?.lid) {
        return normLid;
      }
      return cachedPn;
    }
    return normLid;
  }

  if (remoteJid.endsWith('@s.whatsapp.net')) {
    return jidNormalizedUser(remoteJid);
  }
  return remoteJid;
}

async function handleIncomingChatMessage(sock, msg) {
  if (!msg?.message || msg.key.fromMe) return;
  const rawRemoteJid = msg.key.remoteJid;
  if (
    !rawRemoteJid ||
    rawRemoteJid.endsWith('@broadcast') ||
    rawRemoteJid.endsWith('@newsletter') ||
    rawRemoteJid.endsWith('@bot')
  ) {
    return;
  }

  let replyJid = resolveReplyJid(msg);
  if (replyJid.endsWith('@lid') && !sock?.authState?.creds?.me?.lid && activeSaveCreds) {
    await ensureBotOwnLid(sock, activeSaveCreds);
    if (!sock?.authState?.creds?.me?.lid) {
      const knownPn = lidToPnMap.get(jidNormalizedUser(replyJid));
      if (knownPn) replyJid = knownPn;
    }
  }
  const handled = await commandRouter.handleMessage({
    sock,
    msg,
    replyJid,
    rawRemoteJid,
  });
  if (handled) {
    const cmdToken = extractLeadingBangCommand(msg);
    recordBotAction(
      'command',
      cmdToken
        ? `Perintah ${cmdToken} diproses di Termux Chatbot WA.`
        : 'Perintah baru diproses di Termux Chatbot WA.',
    );
  }
}

async function syncAdminLidMappings(sock) {
  const admins = commandRouter.getAdminNumbers?.() || [];
  for (const digits of admins) {
    const pnJid = `${digits}@s.whatsapp.net`;
    try {
      const [info] = (await sock.onWhatsApp(pnJid)) || [];
      if (info?.lid) {
        recordLidMapping(info.lid, pnJid);
      }
    } catch (_) {}
  }
}

async function ensureBotOwnLid(sock, saveCreds) {
  const me = sock?.authState?.creds?.me;
  if (!me?.id) return;

  if (me.lid) {
    const fixed = formatMeLidWithDevice(me.lid, me.id);
    if (fixed && fixed !== me.lid) {
      me.lid = fixed;
      await saveCreds();
    }
    return;
  }

  try {
    const [info] = (await sock.onWhatsApp(me.id)) || [];
    if (info?.lid) {
      const formatted = formatMeLidWithDevice(info.lid, me.id);
      if (formatted) {
        me.lid = formatted;
        await saveCreds();
        sysLog.info(`LID bot disinkronkan: ${formatted}`);
      }
    }
  } catch (_) {}
}

// One-time automatic cleanup of corrupted Signal session files from pre-fix builds
// (keeps `creds.json` intact so the user never has to re-enter Pairing Code).
async function runOneTimeSessionCleanIfNeeded() {
  const markerPath = path.join(AUTH_DIR, '.clean_v3_done');
  try {
    if (fs.existsSync(markerPath) || !fs.existsSync(AUTH_DIR)) return;
    const files = await fs.promises.readdir(AUTH_DIR);
    let removed = 0;
    for (const f of files) {
      if (f.startsWith('session-') || f.startsWith('sender-key-')) {
        await fs.promises.rm(path.join(AUTH_DIR, f), { force: true });
        removed++;
      }
    }
    await fs.promises.writeFile(markerPath, new Date().toISOString());
    if (removed > 0) {
      sysLog.info(`Membersihkan ${removed} file sesi Signal lama (login tetap aman)`);
    }
  } catch (_) {}
}

async function startWhatsAppBot() {
  if (isStartingSocket) return;
  isStartingSocket = true;
  if (reconnectTimer) {
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
  }

  try {
    if (activeSocket) {
      try {
        activeSocket.ev.removeAllListeners();
        activeSocket.end(undefined);
      } catch (_) {}
      activeSocket = null;
    }

    await runOneTimeSessionCleanIfNeeded();

    const { state, saveCreds } = await useMultiFileAuthState(AUTH_DIR);
    activeSaveCreds = saveCreds;
    if (state.creds?.me?.lid && state.creds?.me?.id) {
      state.creds.me.lid = formatMeLidWithDevice(state.creds.me.lid, state.creds.me.id) || state.creds.me.lid;
    }
    const resolvedVersion = await resolveWhatsAppWebVersion({
      fetchWaWeb: fetchLatestWaWebVersion,
      fetchBaileys: fetchLatestBaileysVersion,
      timeoutMs: 8000,
      forceRefresh: forceVersionRefreshNext,
      cache: waVersionCache,
    });
    forceVersionRefreshNext = false;
    const version = resolvedVersion.version;

    if (!state.creds.registered) {
      await resolvePairingPhoneInteractive();
    }

    pairingRequestedForCurrentSocket = false;

    const sock = makeWASocket({
      version,
      logger,
      auth: {
        creds: state.creds,
        keys: makeCacheableSignalKeyStore(state.keys, logger),
      },
      printQRInTerminal: false,
      browser: ['Ubuntu', 'Chrome', '20.0.04'],
      connectTimeoutMs: 30_000,
      keepAliveIntervalMs: WA_KEEP_ALIVE_MS,
      retryRequestDelayMs: 500,
      markOnlineOnConnect: false,
      syncFullHistory: false,
      shouldSyncHistoryMessage: () => false,
      msgRetryCounterCache,
      userDevicesCache,
      cachedGroupMetadata: async (jid) => getNormalizedGroupMetadata(activeSocket, jid),
      getMessage: async (key) => getStoredMessage(key),
    });

    activeSocket = sock;
    sock.ev.on('creds.update', saveCreds);

    // Keep group metadata cache fresh & normalized per Baileys README recommendation
    sock.ev.on('groups.update', async (events) => {
      for (const ev of events || []) {
        if (!ev?.id) continue;
        try {
          const meta = normalizeGroupMetadataForSend(await sock.groupMetadata(ev.id), {
            recordMapping: recordLidMapping,
            lidToPnMap,
            pnToLidMap,
          });
          groupMetadataCache.set(ev.id, meta);
        } catch (_) {
          groupMetadataCache.del(ev.id);
        }
      }
    });
    sock.ev.on('group-participants.update', async (event) => {
      if (!event?.id) return;
      try {
        const meta = normalizeGroupMetadataForSend(await sock.groupMetadata(event.id), {
          recordMapping: recordLidMapping,
          lidToPnMap,
          pnToLidMap,
        });
        groupMetadataCache.set(event.id, meta);
      } catch (_) {
        groupMetadataCache.del(event.id);
      }
    });

    const ingestContacts = (contacts) => {
      for (const c of contacts || []) {
        if (c?.lid && c?.id) {
          recordLidMapping(c.lid, c.id);
        }
        if (c?.id?.endsWith('@lid') && c?.phoneNumber) {
          recordLidMapping(c.id, c.phoneNumber);
        }
      }
    };
    sock.ev.on('contacts.upsert', ingestContacts);
    sock.ev.on('contacts.update', ingestContacts);

    sock.ev.on('connection.update', async (update) => {
      // Ignore late close/status events from replaced stale sockets
      if (sock !== activeSocket) return;
      const { connection, lastDisconnect, qr } = update;

      if ((qr || connection === 'connecting') && !sock.authState.creds.registered && !pairingRequestedForCurrentSocket) {
        if (qr && cachedPairingPhone) {
          pairingRequestedForCurrentSocket = true;
          try {
            const rawCode = await sock.requestPairingCode(cachedPairingPhone);
            const formattedCode = rawCode?.match(/.{1,4}/g)?.join('-') || rawCode;
            recordBotAction('pairing_code', 'Kode Pairing WhatsApp baru dibuat di Termux.');
            sysLog.info(`Kode pairing WA (${cachedPairingPhone}): ${formattedCode}`);
            sysLog.info('Buka WhatsApp -> Perangkat Tertaut -> Tautkan dengan nomor telepon saja');
          } catch (err) {
            pairingRequestedForCurrentSocket = false;
            sysLog.error(`Gagal meminta pairing code: ${err.message}`);
          }
        }
      }

      if (connection === 'open') {
        isWaConnected = true;
        allowAutoReconnect = true;
        reconnectAttempts = 0;
        forceVersionRefreshNext = false;
        lastDisconnectInfo = null;
        connectedBotNumber = sock.user?.id?.split(':')[0]?.split('@')[0] || cachedPairingPhone || null;
        recordBotAction(
          'wa_connected',
          `Termux Chatbot WA terhubung${connectedBotNumber ? ` (${connectedBotNumber})` : ''}.`,
        );
        sysLog.info(`WhatsApp terhubung (${connectedBotNumber || 'aktif'}, WA Web v${version.join('.')})`);
        sysLog.info(`Jam aktif layanan: ${commandRouter.getScheduleStatus().activeHoursLabel}`);
        const admins = commandRouter.getAdminNumbers?.() || [];
        if (admins.length > 0) {
          sysLog.info(`Admin 24/7: ${admins.map((n) => `+${n}`).join(', ')}`);
        }
        sysLog.info('Perintah aktif: !menu, !sa, !s, !wm, !toimg, !tovid, !togif, !tomp3, !tovn, !smeme, !brat, !status, !sticko');
        ensureBotOwnLid(sock, saveCreds).catch(() => {});
        syncAdminLidMappings(sock).catch(() => {});
      } else if (connection === 'close') {
        isWaConnected = false;
        reconnectAttempts += 1;
        const info = classifyDisconnect(lastDisconnect, {
          attempt: reconnectAttempts,
          isRegistered: Boolean(sock.authState?.creds?.registered),
        });
        lastDisconnectInfo = {
          code: info.statusCode ?? null,
          reason: info.reasonLabel,
          at: new Date().toISOString(),
        };
        recordBotAction('wa_disconnected', `Koneksi WhatsApp Termux terputus (${info.reasonLabel}).`);
        const codeLabel = info.statusCode ?? 'network';
        const detail = info.errorMessage ? ` — ${info.errorMessage}` : '';
        sysLog.warn(`Koneksi WhatsApp terputus (kode=${codeLabel}${detail}) - ${info.reasonLabel}`);
        if (info.hint) {
          sysLog.info(`Saran: ${info.hint}`);
        }
        if (info.shouldReconnect) {
          allowAutoReconnect = true;
          sysLog.info(
            `Menyambung ulang dalam ${(info.delayMs / 1000).toFixed(1)}s (percobaan #${reconnectAttempts})`,
          );
          scheduleReconnect(info.delayMs, {
            forceRefresh: info.forceVersionRefresh,
          });
        } else {
          allowAutoReconnect = false;
        }
      }
    });

    sock.ev.on('messages.upsert', async ({ messages, type }) => {
      for (const msg of messages) {
        if (msg?.messageStubType === proto.WebMessageInfo.StubType.CIPHERTEXT) {
          await healBrokenSession(sock, msg).catch(() => {});
        }
      }
      if (type !== 'notify') return;
      for (const msg of messages) {
        try {
          await handleIncomingChatMessage(sock, msg);
        } catch (err) {
          const remoteTag = msg?.key?.remoteJid ? ` (${msg.key.remoteJid})` : '';
          const errCode = err?.output?.statusCode || err?.data;
          const codeTag = typeof errCode === 'number' ? ` [code=${errCode}]` : '';
          sysLog.error(`Pesan masuk gagal diproses${remoteTag}${codeTag}: ${err?.message || err}`);
        }
      }
    });
  } finally {
    isStartingSocket = false;
  }
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        reject(new Error('Ukuran payload melebihi batas 25 MB.'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      try {
        const raw = Buffer.concat(chunks).toString('utf8');
        resolve(raw ? JSON.parse(raw) : {});
      } catch (_) {
        reject(new Error('Format JSON tidak valid.'));
      }
    });
    req.on('error', reject);
  });
}

function sendJson(res, statusCode, data) {
  const payload = JSON.stringify(data);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'Content-Type, X-Api-Key',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  });
  res.end(payload);
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    sendJson(res, 200, { ok: true });
    return;
  }

  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);

  if (req.method === 'GET' && url.pathname === '/api/status') {
    const sched = commandRouter.getScheduleStatus();
    sendJson(res, 200, {
      ok: true,
      connected: isWaConnected,
      botNumber: connectedBotNumber,
      service: 'sticko-audio-bot',
      authMode: 'pairing-code',
      studioCommands: commandRouter.getCommandNames().length,
      activeHours: sched.activeHoursLabel,
      withinActiveHours: sched.isActive,
      appAudioBridgeActive: isWaConnected,
      waVersion: waVersionCache.version ? waVersionCache.version.join('.') : null,
      lastDisconnect: lastDisconnectInfo,
      lastAction: lastBotAction,
    });
    return;
  }

  if (req.method === 'POST' && url.pathname === '/api/send-audio-sticker') {
    try {
      const body = await readJsonBody(req);
      const clientKey = (req.headers['x-api-key'] || body.apiKey || '').toString().trim();
      if (API_KEY && clientKey !== API_KEY) {
        sendJson(res, 401, { ok: false, message: 'API Key bot tidak sesuai.' });
        return;
      }

      if (!isWaConnected || !activeSocket) {
        sendJson(res, 503, {
          ok: false,
          message: 'Server Bot sedang menyambungkan WhatsApp. Coba beberapa saat lagi.',
        });
        return;
      }

      const rawTargetJid = normalizePhoneToJid(body.targetPhone);
      if (!rawTargetJid) {
        sendJson(res, 400, {
          ok: false,
          message: 'Nomor WhatsApp tujuan tidak valid (gunakan format 08xxx atau 628xxx).',
        });
        return;
      }

      let targetJid = rawTargetJid;
      try {
        const [waCheck] = await activeSocket.onWhatsApp(rawTargetJid);
        if (waCheck && waCheck.exists === false) {
          sendJson(res, 400, {
            ok: false,
            message: 'Nomor WhatsApp penerima tidak terdaftar di WhatsApp.',
          });
          return;
        }
        if (waCheck?.jid) {
          targetJid = jidNormalizedUser(waCheck.jid);
        }
        if (waCheck?.lid && targetJid) {
          recordLidMapping(waCheck.lid, targetJid);
        }
      } catch (_) {}

      if (!checkRateLimit(targetJid)) {
        sendJson(res, 429, {
          ok: false,
          message: 'Terlalu banyak permintaan dalam 1 menit. Tunggu sebentar lalu coba lagi.',
        });
        return;
      }

      const items = Array.isArray(body.stickers) ? body.stickers : [];
      if (items.length === 0 || items.length > 30) {
        sendJson(res, 400, {
          ok: false,
          message: 'Jumlah stiker harus antara 1 sampai 30 stiker.',
        });
        return;
      }

      const useEnvelope = Boolean(body.envelope);
      let sentCount = 0;

      for (let i = 0; i < items.length; i++) {
        const item = items[i];
        const webpB64 = String(item.webpBase64 || '').trim();
        const audioB64 = String(item.audioBase64 || '').trim();
        if (!webpB64 || !audioB64) continue;

        if (i > 0) {
          const baseDelay = i === 1 ? 1400 : 850;
          await sleep(baseDelay);
          const sinceRetry = Date.now() - lastRetryTimestamp;
          if (sinceRetry < 2200) {
            await sleep(2200 - sinceRetry);
          }
        }

        const effectiveTargetJid =
          lidPreferredForPn.get(targetJid) && activeSocket?.authState?.creds?.me?.lid
            ? lidPreferredForPn.get(targetJid)
            : targetJid;

        const webpBuffer = Buffer.from(webpB64, 'base64');
        const rawAudioBuffer = Buffer.from(audioB64, 'base64');
        const ext = String(item.audioExt || 'm4a').replace(/[^a-z0-9]/gi, '') || 'm4a';

        let workDir = null;
        try {
          workDir = await createTempWorkDir();
          const audioInPath = path.join(workDir, `in_${i}.${ext}`);
          await fs.promises.writeFile(audioInPath, rawAudioBuffer);
          // Encode full audio up to MAX_AUDIO_STICKER_DURATION_SECONDS instead of rounding `durationMs`
          // to whole seconds (which previously truncated the trailing fractional second).
          const { opusBuffer, actualSeconds } = await convertToOpusBuffer(
            audioInPath,
            workDir,
            MAX_AUDIO_STICKER_DURATION_SECONDS,
          );

          await mediaSender.sendSoundSticker(activeSocket, effectiveTargetJid, {
            webpBuffer,
            opusBuffer,
            durationSeconds: actualSeconds,
            useEnvelope,
          });
          sentCount++;
        } finally {
          await cleanupDir(workDir);
        }
      }

      if (sentCount === 0) {
        sendJson(res, 400, {
          ok: false,
          message: 'Tidak ada stiker audio valid yang berhasil dikirim.',
        });
        return;
      }

      sysLog.info(`Bridge mengirim ${sentCount} stiker audio -> ${targetJid.split('@')[0]}`);
      recordBotAction(
        'bridge_send',
        `Bot Termux mengirim ${sentCount} stiker audio ke WhatsApp.`,
      );
      sendJson(res, 200, {
        ok: true,
        sentCount,
        targetJid,
        botNumber: connectedBotNumber,
        message: `${sentCount} stiker audio berhasil dikirim ke WhatsApp Anda! Buka ruang chat dari bot lalu simpan ke Favorit.`,
      });
    } catch (err) {
      sysLog.error(`Bridge gagal mengirim: ${err?.message || err}`);
      sendJson(res, 500, {
        ok: false,
        message: `Gagal memproses stiker audio di bot: ${err.message || err}`,
      });
    }
    return;
  }

  sendJson(res, 404, { ok: false, message: 'Endpoint tidak ditemukan.' });
});

function getLocalLanUrls(port) {
  const nets = os.networkInterfaces();
  const urls = [];
  for (const entries of Object.values(nets)) {
    for (const net of entries || []) {
      if (net.family === 'IPv4' && !net.internal) {
        urls.push(`http://${net.address}:${port}`);
      }
    }
  }
  return urls;
}

process.on('unhandledRejection', (reason) => {
  sysLog.error(`UnhandledRejection: ${reason?.message || reason}`);
});

// Prevent 5s Node default keepAliveTimeout from racing Cloudflare HTTP/2 tunnel reuse
server.keepAliveTimeout = 65_000;
server.headersTimeout = 66_000;

server.listen(PORT, '0.0.0.0', () => {
  recordBotAction('server_started', `Server Termux Chatbot WA menyala di port ${PORT}.`);
  const lanUrls = getLocalLanUrls(PORT);
  sysLog.info(`Server Sticko Bot aktif di port ${PORT} (mode pairing-code)`);
  sysLog.info(`Akses lokal: http://127.0.0.1:${PORT}`);
  for (const u of lanUrls) {
    sysLog.info(`Akses LAN: ${u}`);
  }
  sysLog.info(
    `Keep-alive: WA ${Math.round(WA_KEEP_ALIVE_MS / 1000)}s` +
      (NETWORK_PING_MS > 0 ? `, Wi-Fi/Tunnel ${Math.round(NETWORK_PING_MS / 1000)}s` : ''),
  );

  if (NETWORK_PING_MS > 0) {
    networkKeepAlive = startNetworkKeepAlive({
      intervalMs: NETWORK_PING_MS,
      getPublicUrl: readCurrentPublicUrl,
      onNetworkDown: () => {
        sysLog.warn('Koneksi Wi-Fi/internet terputus; menunggu jaringan pulih');
      },
      onNetworkRecovered: () => {
        sysLog.info('Koneksi Wi-Fi/internet pulih kembali');
        if (allowAutoReconnect && !isWaConnected && !isStartingSocket) {
          if (reconnectTimer) {
            clearTimeout(reconnectTimer);
            reconnectTimer = null;
          }
          reconnectAttempts = 0;
          scheduleReconnect(500);
        }
      },
    });
  }

  startWhatsAppBot().catch((err) => {
    reconnectAttempts += 1;
    const retryDelay = computeReconnectDelayMs(reconnectAttempts, 3000);
    sysLog.error(
      `Gagal menjalankan bot WhatsApp (${err?.message || err}); coba lagi dalam ${(retryDelay / 1000).toFixed(1)}s`,
    );
    scheduleReconnect(retryDelay, { forceRefresh: true });
  });
});
