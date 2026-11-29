import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { extractMessageContent } from '@whiskeysockets/baileys';
import { loadBannerImageForWhatsApp } from '../lib/media.js';
import { mediaStudioCommands } from './media-studio.js';

const PREFIX = '!';
const BOT_NAME = process.env.STICKO_BOT_NAME || 'Sticko Bot';
const MAX_CONCURRENT_MEDIA_JOBS = 2;
const MODULE_DIR = path.dirname(fileURLToPath(import.meta.url));
export const DEFAULT_BANNER_WEBP_PATH = path.resolve(MODULE_DIR, '../assets/sticko-banner.webp');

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
} = {}) {
  const commands = new Map();
  const orderedCommands = [];
  const mediaPool = createMediaSemaphore(MAX_CONCURRENT_MEDIA_JOBS);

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
        console.warn('[BrandedCardFallback]', err?.message || err);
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

  function buildMenuText() {
    const status = getBotStatus();
    const uptime = formatUptime(Date.now() - startedAt);
    const botNum = status.botNumber ? `+${status.botNumber}` : 'Aktif';

    const grouped = new Map();
    for (const cmd of orderedCommands) {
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
      ['Status', 'Online'],
      ['Nomor', botNum],
      ['Uptime', uptime],
      ['Prefix', `${PREFIX} (wajib di awal pesan)`],
    ]);

    return [
      `*${BOT_NAME.toUpperCase()}*`,
      `_Stiker & Media Studio_`,
      '',
      infoCard,
      '',
      ...sections.flatMap((s) => [s, '']),
      `> *Cara Pakai:* Kirim media disertai caption perintah, atau balas (reply) media/stiker dengan perintah di atas.`,
    ].join('\n');
  }

  // Category 1: Stiker & Media Studio (shown first in !menu)
  for (const cmd of mediaStudioCommands) {
    register(cmd);
  }

  // Core bot info commands
  register({
    name: 'menu',
    aliases: ['help', 'start'],
    category: 'Info & Sistem',
    usage: '`!menu`',
    description: 'Menampilkan informasi bot & daftar perintah',
    mediaJob: false,
    async execute({ sock, msg, replyJid }) {
      await sendBrandedCard(sock, replyJid, buildMenuText(), msg);
      console.log(`[!menu] Terkirim -> ${replyJid.split('@')[0]}`);
    },
  });

  register({
    name: 'status',
    aliases: ['ping', 'runtime'],
    category: 'Info & Sistem',
    usage: '`!status` / `!ping`',
    description: 'Cek latensi respon, uptime, & status server',
    mediaJob: false,
    async execute({ sock, msg, replyJid, receivedAt }) {
      const latencyMs = Math.max(Date.now() - receivedAt, 1);
      const memMb = (process.memoryUsage().rss / (1024 * 1024)).toFixed(1);
      const uptime = formatUptime(Date.now() - startedAt);
      const st = getBotStatus();
      const statusCard = formatKeyValueBlock([
        ['Respon', `${latencyMs} ms`],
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
          `> Ketik \`!menu\` untuk melihat seluruh perintah.`,
        ].join('\n'),
        { quoted: msg },
      );
      console.log(`[!status] (${latencyMs}ms) -> ${replyJid.split('@')[0]}`);
    },
  });

  register({
    name: 'sticko',
    aliases: ['apk'],
    category: 'Info & Sistem',
    usage: '`!sticko`',
    description: 'Panduan koneksi aplikasi Android Sticko',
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
          `> Untuk membuat stiker langsung dari chat ini, ketik \`!menu\`.`,
        ].join('\n'),
        msg,
      );
      console.log(`[!sticko] Terkirim -> ${replyJid.split('@')[0]}`);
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
    const receivedAt = Date.now();
    const rawText = extractCommandText(msg);
    const parsed = parseBangCommand(rawText);
    if (!parsed) return false;

    const isGroup = String(rawRemoteJid || '').endsWith('@g.us');
    const cmd = commands.get(parsed.name);

    if (!cmd) {
      // Only notify on unknown `!command` in direct chat so groups stay noise-free
      if (!isGroup) {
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

    const senderKey = String(msg.key.participant || replyJid);
    const throttle = checkBurstThrottle(senderKey);
    if (throttle.throttled) {
      if (throttle.shouldNotify) {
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
      commandName: parsed.name,
      argsText: parsed.argsText,
      sender,
      logger,
      receivedAt,
      downloadMedia,
    };

    if (cmd.mediaJob) {
      await mediaPool.run(() => cmd.execute(ctx));
    } else {
      await cmd.execute(ctx);
    }
    return true;
  }

  return {
    handleMessage,
    buildMenuText,
    getCommandNames: () => [...commands.keys()],
  };
}
