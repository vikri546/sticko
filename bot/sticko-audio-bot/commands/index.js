import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { extractMessageContent } from '@whiskeysockets/baileys';
import { loadBannerImageForWhatsApp, MAX_STICKER_DURATION_SECONDS } from '../lib/media.js';
import { sysLog } from '../lib/logger.js';
import { mediaStudioCommands } from './media-studio.js';
import { channelStudioCommands } from './channel-studio.js';

const PREFIX = '!';
const BOT_NAME = process.env.STICKO_BOT_NAME || 'Sticko Bot';
const STICKO_APP_URL =
  (process.env.STICKO_APP_DOWNLOAD_URL || '').trim() ||
  'https://github.com/vikri546/sticko/releases/latest';
export const STICKO_CHANNEL_URL =
  (process.env.STICKO_CHANNEL_URL || '').trim() ||
  'https://whatsapp.com/channel/0029VbAljqF90x2s4eNaCk0A';
const MAX_CONCURRENT_MEDIA_JOBS = 2;
const MODULE_DIR = path.dirname(fileURLToPath(import.meta.url));
export const DEFAULT_BANNER_WEBP_PATH = path.resolve(MODULE_DIR, '../assets/sticko-banner.webp');

export const DEFAULT_ADMIN_NUMBERS = Object.freeze([]);

export function normalizeAdminPhoneDigits(raw) {
  const str = String(raw || '').trim();
  if (!str || str.endsWith('@g.us') || str.endsWith('@lid')) return '';
  const userPart = str.split('@')[0].split(':')[0];
  let digits = userPart.replace(/\D/g, '');
  if (!digits) return '';
  if (digits.startsWith('08')) {
    digits = '62' + digits.slice(1);
  } else if (digits.startsWith('8')) {
    digits = '62' + digits;
  }
  if (digits.length < 8 || digits.length > 16) return '';
  return digits;
}

export function parseAdminNumbers(input) {
  const rawList = Array.isArray(input)
    ? input
    : typeof input === 'string'
      ? input.split(/[,\s]+/)
      : process.env.BOT_ADMIN_NUMBERS !== undefined
        ? process.env.BOT_ADMIN_NUMBERS.split(/[,\s]+/)
        : [...DEFAULT_ADMIN_NUMBERS];
  const set = new Set();
  for (const item of rawList) {
    const normalized = normalizeAdminPhoneDigits(item);
    if (normalized) set.add(normalized);
  }
  return set;
}

export function isAdminSender({ msg, replyJid, rawRemoteJid } = {}, adminSet) {
  if (!adminSet || adminSet.size === 0) return false;
  const isGroup = String(rawRemoteJid || '').endsWith('@g.us');
  const key = msg?.key || {};
  const candidates = [
    key.participantPn,
    key.participant,
    key.senderPn,
    key.remoteJidAlt,
    ...(isGroup ? [] : [replyJid, rawRemoteJid, key.remoteJid]),
  ];
  for (const cand of candidates) {
    const digits = normalizeAdminPhoneDigits(cand);
    if (digits && adminSet.has(digits)) {
      return true;
    }
  }
  return false;
}

export const DEFAULT_OPERATING_SCHEDULE = Object.freeze({
  enabled: process.env.BOT_SCHEDULE_ENABLED !== 'false',
  startHour: Number(process.env.BOT_ACTIVE_START_HOUR ?? 19), // 7:00 PM
  endHour: Number(process.env.BOT_ACTIVE_END_HOUR ?? 21), // 9:00 PM
  tzOffsetMinutes: Number(process.env.BOT_TZ_OFFSET_MINUTES ?? 420), // UTC+7 (WIB)
  tzLabel: (process.env.BOT_TZ_LABEL || 'WIB').trim() || 'WIB',
  cooldownMs: Number(process.env.BOT_OFF_HOURS_COOLDOWN_MS ?? 60_000),
});

function formatHour24(hour) {
  return `${String(((hour % 24) + 24) % 24).padStart(2, '0')}:00`;
}

function formatHour12(hour) {
  const h = ((hour % 24) + 24) % 24;
  const suffix = h >= 12 ? 'PM' : 'AM';
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12} ${suffix}`;
}

export function formatActiveHoursLabel(schedule = DEFAULT_OPERATING_SCHEDULE) {
  const cfg = { ...DEFAULT_OPERATING_SCHEDULE, ...schedule };
  return `${formatHour24(cfg.startHour)} - ${formatHour24(cfg.endHour)} ${cfg.tzLabel} (${formatHour12(cfg.startHour)} - ${formatHour12(cfg.endHour)})`;
}

export function getOperatingScheduleStatus(nowMs = Date.now(), schedule = DEFAULT_OPERATING_SCHEDULE) {
  const cfg = { ...DEFAULT_OPERATING_SCHEDULE, ...schedule };
  const shifted = new Date(nowMs + cfg.tzOffsetMinutes * 60_000);
  const hour = shifted.getUTCHours();
  const minute = shifted.getUTCMinutes();
  const currentMinutes = hour * 60 + minute;
  const startMinutes = cfg.startHour * 60;
  const endMinutes = cfg.endHour * 60;

  let isActive;
  if (!cfg.enabled) {
    isActive = true;
  } else if (startMinutes <= endMinutes) {
    isActive = currentMinutes >= startMinutes && currentMinutes < endMinutes;
  } else {
    isActive = currentMinutes >= startMinutes || currentMinutes < endMinutes;
  }

  const currentTimeLabel = `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')} ${cfg.tzLabel}`;
  return {
    enabled: Boolean(cfg.enabled),
    isActive,
    currentTimeLabel,
    activeHoursLabel: formatActiveHoursLabel(cfg),
    tzLabel: cfg.tzLabel,
  };
}

export function buildOffHoursAutoReply(nowMs = Date.now(), schedule = DEFAULT_OPERATING_SCHEDULE) {
  const st = getOperatingScheduleStatus(nowMs, schedule);
  const infoCard = formatKeyValueBlock([
    ['Status', 'Chatbot WA Istirahat'],
    ['Jam Aktif', st.activeHoursLabel],
    ['Jadwal', 'Setiap hari'],
    ['Waktu Kini', st.currentTimeLabel],
  ]);

  return [
    `*${BOT_NAME.toUpperCase()} — DI LUAR JAM AKTIF*`,
    '',
    infoCard,
    '',
    `Mohon maaf, perintah chatbot WhatsApp (\`!menu\`, \`!sa\`, \`!s\`, dan lainnya) saat ini sedang tidak aktif.`,
    'Silakan kirim ulang perintah chat Anda pada jam operasional di atas.',
  ].join('\n');
}

export function buildChannelPromoBlock({ compact = false } = {}) {
  if (compact) {
    return [
      '*CHANNEL STICKO*',
      `Gabung Channel Sticko untuk stiker audio & info update APK tiap hari:\n${STICKO_CHANNEL_URL}`,
    ].join('\n');
  }
  return [
    '*CHANNEL WHATSAPP STICKO*',
    'Gabung ke Channel Sticko untuk mendapatkan stiker audio dan info update APK Sticko tiap harinya:',
    STICKO_CHANNEL_URL,
  ].join('\n');
}

export function buildOffHoursStickoAppReply(schedule = DEFAULT_OPERATING_SCHEDULE) {
  const activeHours = formatActiveHoursLabel(schedule);
  const appCard = formatKeyValueBlock([
    ['Stiker Audio', 'Tetap aktif via Aplikasi Sticko'],
    ['Perintah WA', `Hanya aktif ${activeHours}`],
  ]);

  return [
    '*TETAP BISA BUAT STIKER AUDIO LEWAT APLIKASI STICKO*',
    '',
    appCard,
    '',
    'Meskipun di luar jam aktif chatbot WA, Anda tetap dapat membuat dan mengirim *Stiker Audio* selama server bot menyala melalui aplikasi *Sticko*:',
    '1. Buka aplikasi *Sticko* lalu pilih atau buat paket *Video Audio*.',
    `2. Tambahkan video bersuara (maksimal ${MAX_STICKER_DURATION_SECONDS} detik) dan sesuaikan tampilannya.`,
    '3. Ketuk *Kirim Stiker Bersuara via Bot WA*, masukkan nomor WhatsApp Anda, lalu kirim.',
    '',
    `Unduh aplikasi Sticko: ${STICKO_APP_URL}`,
    '',
    buildChannelPromoBlock(),
    '',
    '> Catatan: Fitur perintah chat lainnya (`!s`, `!wm`, `!toimg`, `!tovid`, `!tomp3`, `!tovn`, `!smeme`, `!brat`) hanya dapat digunakan pada jam aktif chatbot.',
  ].join('\n');
}

export function extractCommandText(msg) {
  const content = extractMessageContent(msg?.message);
  if (!content) return '';
  return String(
    content.conversation ||
      content.extendedTextMessage?.text ||
      content.imageMessage?.caption ||
      content.videoMessage?.caption ||
      content.documentMessage?.caption ||
      '',
  ).trim();
}

// Strict `!` command parser: bot only responds to messages beginning with `!command`
export function parseBangCommand(rawText) {
  const text = String(rawText || '').trim();
  if (!text.startsWith(PREFIX)) return null;
  const match = text.match(/^!([a-z0-9_-]+)(?:[\s\n]+([\s\S]*))?$/i);
  if (!match) return null;
  return {
    name: match[1].toLowerCase(),
    argsText: (match[2] || '').trim(),
    raw: text,
  };
}

export function formatUptime(ms) {
  const totalSec = Math.max(Math.floor(ms / 1000), 0);
  const days = Math.floor(totalSec / 86400);
  const hours = Math.floor((totalSec % 86400) / 3600);
  const mins = Math.floor((totalSec % 3600) / 60);
  const secs = totalSec % 60;
  const parts = [];
  if (days > 0) parts.push(`${days}h`);
  if (hours > 0 || days > 0) parts.push(`${hours}j`);
  if (mins > 0 || hours > 0 || days > 0) parts.push(`${mins}m`);
  parts.push(`${secs}d`);
  return parts.join(' ');
}

function formatKeyValueBlock(rows) {
  const maxKeyLen = Math.max(...rows.map(([k]) => k.length));
  const body = rows.map(([k, v]) => `${k.padEnd(maxKeyLen, ' ')} : ${v}`).join('\n');
  return '```' + body + '```';
}

function createMediaSemaphore(maxConcurrent) {
  let active = 0;
  const queue = [];

  return {
    getActiveCount: () => active,
    getQueueLength: () => queue.length,
    async run(fn) {
      if (active >= maxConcurrent) {
        await new Promise((resolve) => queue.push(resolve));
      }
      active++;
      try {
        return await fn();
      } finally {
        active--;
        const next = queue.shift();
        if (next) next();
      }
    },
  };
}

export function createCommandRouter({
  sender,
  logger,
  startedAt = Date.now(),
  getBotStatus = () => ({}),
  bannerPath = DEFAULT_BANNER_WEBP_PATH,
  downloadMedia,
  now = () => Date.now(),
  schedule = DEFAULT_OPERATING_SCHEDULE,
  adminNumbers,
  channelConfigPath,
  newsletterFetch,
} = {}) {
  const scheduleCfg = { ...DEFAULT_OPERATING_SCHEDULE, ...schedule };
  const adminNumberSet = parseAdminNumbers(adminNumbers);
  const commands = new Map();
  const orderedCommands = [];
  const mediaPool = createMediaSemaphore(MAX_CONCURRENT_MEDIA_JOBS);
  const lastOffHoursNotice = new Map();

  async function reactSafe(sock, replyJid, msg, emoji) {
    if (typeof sender?.sendReaction !== 'function') return;
    try {
      await sender.sendReaction(sock, replyJid, msg, emoji);
    } catch (_) {}
  }

  async function sendBrandedCard(sock, replyJid, captionText, msg) {
    if (typeof sender?.sendImage === 'function') {
      try {
        const banner = await loadBannerImageForWhatsApp(bannerPath);
        if (banner) {
          await sender.sendImage(sock, replyJid, {
            ...banner,
            caption: captionText,
            quoted: msg,
          });
          return;
        }
      } catch (err) {
        sysLog.warn(`Fallback teks kartu banner: ${err?.message || err}`);
      }
    }
    await sender.sendText(sock, replyJid, captionText, { quoted: msg });
  }

  function register(cmd) {
    orderedCommands.push(cmd);
    commands.set(cmd.name.toLowerCase(), cmd);
    for (const alias of cmd.aliases || []) {
      commands.set(alias.toLowerCase(), cmd);
    }
  }

  function buildMenuText({ isAdmin = false } = {}) {
    const status = getBotStatus();
    const uptime = formatUptime(Date.now() - startedAt);
    const botNum = status.botNumber ? `+${status.botNumber}` : 'Aktif';

    const grouped = new Map();
    for (const cmd of orderedCommands) {
      if (cmd.adminOnly && !isAdmin) continue;
      const cat = cmd.category || 'Lainnya';
      if (!grouped.has(cat)) grouped.set(cat, []);
      grouped.get(cat).push(cmd);
    }

    const sections = [];
    for (const [category, list] of grouped.entries()) {
      const rows = list.map((c) => `- ${c.usage} — ${c.description}`);
      sections.push(`*${category.toUpperCase()}*\n${rows.join('\n')}`);
    }

    const infoCard = formatKeyValueBlock([
      ['Status', `Online (${uptime})`],
      ['Jam Aktif', formatActiveHoursLabel(scheduleCfg)],
      ['Nomor', botNum],
    ]);

    return [
      `*${BOT_NAME.toUpperCase()} — Stiker & Media Studio*`,
      '',
      infoCard,
      '',
      ...sections.flatMap((s) => [s, '']),
      buildChannelPromoBlock({ compact: true }),
    ].join('\n');
  }

  // Category 1: Stiker & Media Studio (shown first in !menu)
  for (const cmd of mediaStudioCommands) {
    register(cmd);
  }

  // Admin-only Channel / Newsletter commands (!setch, !postch)
  for (const cmd of channelStudioCommands) {
    register(cmd);
  }

  // Core bot info commands
  register({
    name: 'menu',
    aliases: ['help', 'start'],
    category: 'Info & Sistem',
    usage: '`!menu`',
    description: 'Daftar perintah & info bot',
    mediaJob: false,
    async execute({ sock, msg, replyJid, isAdmin }) {
      await sendBrandedCard(sock, replyJid, buildMenuText({ isAdmin }), msg);
      sysLog.info(`!menu terkirim -> ${replyJid.split('@')[0]}`);
    },
  });

  register({
    name: 'status',
    aliases: ['ping', 'runtime'],
    category: 'Info & Sistem',
    usage: '`!status` / `!ping`',
    description: 'Cek latensi, uptime & server',
    mediaJob: false,
    async execute({ sock, msg, replyJid, receivedAt }) {
      const latencyMs = Math.max(now() - receivedAt, 1);
      const memMb = (process.memoryUsage().rss / (1024 * 1024)).toFixed(1);
      const uptime = formatUptime(Date.now() - startedAt);
      const st = getBotStatus();
      const statusCard = formatKeyValueBlock([
        ['Respon', `${latencyMs} ms`],
        ['Jam Aktif', formatActiveHoursLabel(scheduleCfg)],
        ['Uptime', uptime],
        ['Memori', `${memMb} MB`],
        ['Antrean', `${mediaPool.getActiveCount()} aktif / ${mediaPool.getQueueLength()} antre`],
        ['Bridge', st.connected ? 'Terhubung' : 'Menyambungkan'],
      ]);
      await sender.sendText(
        sock,
        replyJid,
        [
          `*STATUS ${BOT_NAME.toUpperCase()}*`,
          '',
          statusCard,
          '',
          buildChannelPromoBlock(),
          '',
          `> Ketik \`!menu\` untuk melihat seluruh perintah.`,
        ].join('\n'),
        { quoted: msg },
      );
      sysLog.info(`!status (${latencyMs}ms) -> ${replyJid.split('@')[0]}`);
    },
  });

  register({
    name: 'sticko',
    aliases: ['apk'],
    category: 'Info & Sistem',
    usage: '`!sticko`',
    description: 'Panduan koneksi APK Sticko',
    mediaJob: false,
    async execute({ sock, msg, replyJid }) {
      await sendBrandedCard(
        sock,
        replyJid,
        [
          `*INTEGRASI APLIKASI STICKO*`,
          '',
          `Hubungkan aplikasi Android Sticko untuk mengirim koleksi stiker audio langsung ke WhatsApp Anda:`,
          `1. Buka aplikasi *Sticko* lalu pilih koleksi Stiker Audio.`,
          `2. Ketuk *Kirim Stiker Bersuara via Bot WA*.`,
          `3. Masukkan nomor WhatsApp Anda lalu kirim.`,
          '',
          `Jam aktif layanan: Setiap hari, ${formatActiveHoursLabel(scheduleCfg)}.`,
          '',
          buildChannelPromoBlock(),
          '',
          `> Untuk membuat stiker langsung dari chat ini, ketik \`!menu\`.`,
        ].join('\n'),
        msg,
      );
      sysLog.info(`!sticko terkirim -> ${replyJid.split('@')[0]}`);
    },
  });

  // Sliding-window anti-flood guard (allows normal back-to-back commands without silent drops)
  const burstHistory = new Map();
  const lastThrottleNotice = new Map();
  const BURST_WINDOW_MS = 10_000;
  const BURST_MAX_COMMANDS = 6;

  function checkBurstThrottle(senderKey) {
    const now = Date.now();
    const history = (burstHistory.get(senderKey) || []).filter((ts) => now - ts < BURST_WINDOW_MS);
    if (history.length >= BURST_MAX_COMMANDS) {
      const shouldNotify = now - (lastThrottleNotice.get(senderKey) || 0) >= BURST_WINDOW_MS;
      if (shouldNotify) lastThrottleNotice.set(senderKey, now);
      return { throttled: true, shouldNotify };
    }
    history.push(now);
    burstHistory.set(senderKey, history);
    if (burstHistory.size > 500) {
      for (const [k, list] of burstHistory.entries()) {
        if (!list.length || now - list[list.length - 1] > 60_000) burstHistory.delete(k);
      }
    }
    return { throttled: false, shouldNotify: false };
  }

  async function handleMessage({ sock, msg, replyJid, rawRemoteJid }) {
    const receivedAt = now();
    const rawText = extractCommandText(msg);
    const parsed = parseBangCommand(rawText);
    if (!parsed) return false;

    const isGroup = String(rawRemoteJid || '').endsWith('@g.us');
    const cmd = commands.get(parsed.name);
    const isAdmin = isAdminSender({ msg, replyJid, rawRemoteJid }, adminNumberSet);

    // Operating-hours guard (default 19:00 - 21:00 WIB / 7 PM - 9 PM every day; admins bypass 24/7)
    const scheduleStatus = getOperatingScheduleStatus(receivedAt, scheduleCfg);
    if (!scheduleStatus.isActive && !isAdmin) {
      if (!isGroup || cmd) {
        const senderKey = String(msg.key.participant || replyJid);
        const lastSent = lastOffHoursNotice.get(senderKey) || 0;
        const cooldown = Math.max(Number(scheduleCfg.cooldownMs) || 0, 0);
        if (cooldown === 0 || receivedAt - lastSent >= cooldown) {
          lastOffHoursNotice.set(senderKey, receivedAt);
          if (lastOffHoursNotice.size > 500) {
            for (const [k, ts] of lastOffHoursNotice.entries()) {
              if (receivedAt - ts > Math.max(cooldown, 60_000)) lastOffHoursNotice.delete(k);
            }
          }
          await reactSafe(sock, replyJid, msg, '⏰');
          await sender.sendText(
            sock,
            replyJid,
            buildOffHoursAutoReply(receivedAt, scheduleCfg),
            { quoted: msg },
          );
          await sender.sendText(
            sock,
            replyJid,
            buildOffHoursStickoAppReply(scheduleCfg),
          );
          sysLog.info(`Luar jam aktif, balasan otomatis terkirim -> ${replyJid.split('@')[0]} (!${parsed.name})`);
        }
      }
      return false;
    }

    if (!cmd) {
      // Only notify on unknown `!command` in direct chat so groups stay noise-free
      if (!isGroup) {
        await reactSafe(sock, replyJid, msg, '❓');
        await sender.sendText(
          sock,
          replyJid,
          [
            `*PERINTAH TIDAK DIKENALI*`,
            `Perintah \`!${parsed.name}\` tidak tersedia.`,
            '',
            `> Ketik \`!menu\` untuk melihat daftar perintah ${BOT_NAME}.`,
          ].join('\n'),
          { quoted: msg },
        );
      }
      return false;
    }

    if (cmd.adminOnly && !isAdmin) {
      if (!isGroup) {
        await reactSafe(sock, replyJid, msg, '⛔');
        await sender.sendText(
          sock,
          replyJid,
          `*AKSES TERBATAS*\nPerintah \`!${parsed.name}\` hanya dapat digunakan oleh admin ${BOT_NAME}.`,
          { quoted: msg },
        );
      }
      return false;
    }

    const senderKey = String(msg.key.participant || replyJid);
    const throttle = checkBurstThrottle(senderKey);
    if (throttle.throttled) {
      if (throttle.shouldNotify) {
        await reactSafe(sock, replyJid, msg, '⚠️');
        await sender.sendText(
          sock,
          replyJid,
          '*PERHATIAN*\nTerlalu banyak perintah dalam waktu singkat. Tunggu beberapa detik lalu coba lagi.',
          { quoted: msg },
        );
      }
      return false;
    }

    const ctx = {
      sock,
      msg,
      replyJid,
      rawRemoteJid,
      isGroup,
      isAdmin,
      commandName: parsed.name,
      argsText: parsed.argsText,
      sender,
      logger,
      receivedAt,
      downloadMedia,
      channelConfigPath,
      newsletterFetch,
    };

    // React with processing emoji when command starts, then update to a matching emoji when done
    await reactSafe(sock, replyJid, msg, '⏳');
    try {
      const outcome = cmd.mediaJob
        ? await mediaPool.run(() => cmd.execute(ctx))
        : await cmd.execute(ctx);
      const finalEmoji =
        outcome === 'error'
          ? '❌'
          : outcome === 'warn'
            ? '⚠️'
            : cmd.doneEmoji || '✅';
      await reactSafe(sock, replyJid, msg, finalEmoji);
      return true;
    } catch (err) {
      await reactSafe(sock, replyJid, msg, '❌');
      throw err;
    }
  }

  return {
    handleMessage,
    buildMenuText,
    getScheduleStatus: () => getOperatingScheduleStatus(now(), scheduleCfg),
    getAdminNumbers: () => [...adminNumberSet],
    getCommandNames: () => [...commands.keys()],
  };
}
