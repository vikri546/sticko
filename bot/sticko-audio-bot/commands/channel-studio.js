import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { downloadMediaMessage } from '@whiskeysockets/baileys';
import {
  cleanupDir,
  convertImageToStaticWebpBuffer,
  convertToOpusBuffer,
  convertVideoToAnimatedWebpBuffer,
  createTempWorkDir,
  MAX_AUDIO_STICKER_DURATION_SECONDS,
  MAX_STICKER_DURATION_SECONDS,
  probeMediaInfo,
} from '../lib/media.js';
import { injectStickerExif, isAnimatedWebp } from '../lib/webp-exif.js';
import { sysLog } from '../lib/logger.js';
import { parseWatermarkArgs, resolveTargetMedia } from './media-studio.js';

const MODULE_DIR = path.dirname(fileURLToPath(import.meta.url));
export const DEFAULT_CHANNEL_CONFIG_PATH = path.resolve(MODULE_DIR, '../.channel_config.json');
const MAX_INCOMING_MEDIA_BYTES = 25 * 1024 * 1024;
const CATEGORY = 'Admin Saluran';

function formatUsageGuide(title, intro, examples) {
  return [
    `*FORMAT PERINTAH — ${title}*`,
    '',
    intro,
    ...examples.map((ex) => `- ${ex}`),
    '',
    `> Perintah ini khusus untuk Admin Sticko Bot.`,
  ].join('\n');
}

function formatNotice(heading, detail) {
  return `*${heading}*\n${detail}`;
}

export function parseChannelReference(rawInput) {
  const token = String(rawInput || '').trim();
  if (!token) return null;

  // Direct newsletter JID (e.g. 120363123456789012@newsletter)
  const jidMatch = token.match(/^(\d{10,25})@newsletter$/i);
  if (jidMatch) {
    return { type: 'jid', value: `${jidMatch[1]}@newsletter` };
  }

  // WhatsApp Channel link (e.g. https://whatsapp.com/channel/0029VaXXXXXX)
  const urlMatch = token.match(
    /^(?:https?:\/\/)?(?:www\.)?whatsapp\.com\/channel\/([A-Za-z0-9_-]{10,64})\/?(?:\?.*)?$/i,
  );
  if (urlMatch) {
    return { type: 'invite', value: urlMatch[1] };
  }

  // Raw WhatsApp Channel invite code (usually starts with 0029...)
  if (/^0029[A-Za-z0-9_-]{8,56}$/.test(token)) {
    return { type: 'invite', value: token };
  }

  return null;
}

export function parsePostChannelArgs(rawArgs) {
  const trimmed = String(rawArgs || '').trim();
  if (!trimmed) {
    return { channelRef: null, watermarkText: '' };
  }
  const firstSpace = trimmed.search(/\s/);
  const firstToken = firstSpace === -1 ? trimmed : trimmed.slice(0, firstSpace);
  const rest = firstSpace === -1 ? '' : trimmed.slice(firstSpace).trim();

  const ref = parseChannelReference(firstToken);
  if (ref) {
    return { channelRef: ref, watermarkText: rest };
  }
  return { channelRef: null, watermarkText: trimmed };
}

export function loadDefaultChannel(configPath = DEFAULT_CHANNEL_CONFIG_PATH) {
  const envRaw = (process.env.STICKO_DEFAULT_CHANNEL || '').trim();
  try {
    if (fs.existsSync(configPath)) {
      const parsed = JSON.parse(fs.readFileSync(configPath, 'utf8'));
      if (parsed?.jid && String(parsed.jid).endsWith('@newsletter')) {
        return {
          jid: String(parsed.jid),
          name: String(parsed.name || parsed.jid),
          inviteCode: parsed.inviteCode ? String(parsed.inviteCode) : null,
        };
      }
    }
  } catch (_) {}

  if (envRaw) {
    const ref = parseChannelReference(envRaw);
    if (ref?.type === 'jid') {
      return { jid: ref.value, name: ref.value, inviteCode: null };
    }
  }
  return null;
}

export function saveDefaultChannel(channelInfo, configPath = DEFAULT_CHANNEL_CONFIG_PATH) {
  const payload = {
    jid: channelInfo.jid,
    name: channelInfo.name || channelInfo.jid,
    inviteCode: channelInfo.inviteCode || null,
    updatedAt: new Date().toISOString(),
  };
  fs.writeFileSync(configPath, `${JSON.stringify(payload, null, 2)}\n`, 'utf8');
  return payload;
}

export function clearDefaultChannel(configPath = DEFAULT_CHANNEL_CONFIG_PATH) {
  if (fs.existsSync(configPath)) {
    fs.rmSync(configPath, { force: true });
  }
}

export async function resolveNewsletterTarget(sock, channelRef) {
  if (!channelRef) {
    throw new Error('Link atau JID saluran tidak valid.');
  }

  let jid = channelRef.type === 'jid' ? channelRef.value : '';
  let name = jid;
  let role = '';
  let inviteCode = channelRef.type === 'invite' ? channelRef.value : null;

  if (typeof sock?.newsletterMetadata === 'function') {
    const meta = await sock.newsletterMetadata(
      channelRef.type === 'invite' ? 'invite' : 'jid',
      channelRef.value,
    );
    if (meta?.id && String(meta.id).endsWith('@newsletter')) {
      jid = String(meta.id);
    }
    if (meta?.name) {
      name = String(meta.name);
    }
    const rawRole = meta?.viewer_metadata?.role || meta?.role || '';
    if (rawRole) {
      role = String(rawRole).toUpperCase();
    }
  }

  if (!jid || !jid.endsWith('@newsletter')) {
    throw new Error(
      'Gagal menemukan ID Saluran (@newsletter). Pastikan link saluran benar dan bot sudah terhubung.',
    );
  }

  if (role && role !== 'OWNER' && role !== 'ADMIN') {
    throw new Error(
      `Nomor bot berstatus ${role} di saluran "${name || jid}". Jadikan nomor bot sebagai Admin Saluran terlebih dahulu.`,
    );
  }

  return { jid, name: name || jid, role: role || 'UNKNOWN', inviteCode };
}

async function downloadCheckedMedia(sock, target, logger, downloadFn = downloadMediaMessage) {
  const declaredBytes = Number(target.info?.fileLength || 0);
  if (declaredBytes > MAX_INCOMING_MEDIA_BYTES) {
    throw new Error('Ukuran media terlalu besar (maksimal 25 MB).');
  }
  const buffer = await downloadFn(
    target.targetMsg,
    'buffer',
    {},
    { logger, reuploadRequest: sock.updateMediaMessage },
  );
  if (!Buffer.isBuffer(buffer) || buffer.byteLength === 0) {
    throw new Error('Gagal mengunduh media dari WhatsApp.');
  }
  if (buffer.byteLength > MAX_INCOMING_MEDIA_BYTES) {
    throw new Error('Ukuran media melebihi batas maksimal 25 MB.');
  }
  return buffer;
}

export const channelStudioCommands = [
  {
    name: 'setch',
    aliases: ['setchannel', 'setsaluran'],
    category: CATEGORY,
    usage: '`!setch <link>`',
    description: 'Atur saluran WA default',
    mediaJob: false,
    adminOnly: true,
    doneEmoji: '✅',
    async execute({ sock, msg, replyJid, argsText, sender, channelConfigPath }) {
      const cfgPath = channelConfigPath || DEFAULT_CHANNEL_CONFIG_PATH;
      const trimmed = String(argsText || '').trim();

      if (!trimmed) {
        const current = loadDefaultChannel(cfgPath);
        if (current) {
          await sender.sendText(
            sock,
            replyJid,
            [
              '*SALURAN DEFAULT AKTIF*',
              '',
              `Nama : ${current.name}`,
              `JID  : ${current.jid}`,
              '',
              '> Kirim/balas video dengan `!postch` untuk langsung mem-posting stiker ke saluran ini.',
              '> Ketik `!setch hapus` untuk menghapus saluran default.',
            ].join('\n'),
            { quoted: msg },
          );
          return 'ok';
        }
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'ATUR SALURAN DEFAULT',
            'Tetapkan link Saluran WhatsApp agar cukup mengetik `!postch` tanpa menempel link ulang:',
            [
              '`!setch https://whatsapp.com/channel/0029VaXXXXXX`',
              '`!setch 120363XXXXXXXXXX@newsletter`',
              '`!setch hapus` — hapus saluran default',
            ],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      if (['hapus', 'reset', 'clear'].includes(trimmed.toLowerCase())) {
        clearDefaultChannel(cfgPath);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice('SALURAN DIHAPUS', 'Pengaturan saluran WhatsApp default telah dibersihkan.'),
          { quoted: msg },
        );
        return 'ok';
      }

      const ref = parseChannelReference(trimmed.split(/\s+/)[0]);
      if (!ref) {
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'FORMAT TIDAK VALID',
            'Gunakan link saluran (`https://whatsapp.com/channel/...`) atau JID (`120363...@newsletter`).',
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      try {
        const resolved = await resolveNewsletterTarget(sock, ref);
        saveDefaultChannel(resolved, cfgPath);
        await sender.sendText(
          sock,
          replyJid,
          [
            '*SALURAN DEFAULT TERSIMPAN*',
            '',
            `Nama : ${resolved.name}`,
            `JID  : ${resolved.jid}`,
            '',
            '> Pastikan nomor bot adalah Admin di saluran ini. Sekarang kirim/balas media dengan `!postch`.',
          ].join('\n'),
          { quoted: msg },
        );
        sysLog.info(`!setch saluran default diset -> ${resolved.jid} (${resolved.name})`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!setch gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice('GAGAL MENGATUR SALURAN', err?.message || 'Tidak dapat memuat info saluran.'),
          { quoted: msg },
        );
        return 'error';
      }
    },
  },
  {
    name: 'postch',
    aliases: ['chsa', 'postsaluran', 'saluran'],
    category: CATEGORY,
    usage: '`!postch [link]`',
    description: 'Post stiker/audio ke Saluran WA',
    mediaJob: true,
    adminOnly: true,
    doneEmoji: '📢',
    async execute({
      sock,
      msg,
      replyJid,
      argsText,
      sender,
      logger,
      downloadMedia,
      channelConfigPath,
      newsletterFetch,
    }) {
      const cfgPath = channelConfigPath || DEFAULT_CHANNEL_CONFIG_PATH;
      const target = resolveTargetMedia(msg, ['video', 'image', 'sticker'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'POST STIKER KE SALURAN',
            `Kirim atau balas video bersuara (maks ${MAX_AUDIO_STICKER_DURATION_SECONDS} detik), video tanpa suara (maks ${MAX_STICKER_DURATION_SECONDS} detik), foto, atau stiker lalu ketik:`,
            [
              '`!postch` (memakai saluran dari `!setch`)',
              '`!postch https://whatsapp.com/channel/0029VaXXXXXX`',
              '`!postch https://whatsapp.com/channel/0029VaXXXXXX Paket|Author`',
            ],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      const { channelRef, watermarkText } = parsePostChannelArgs(argsText);
      const savedChannel = loadDefaultChannel(cfgPath);
      const effectiveRef =
        channelRef || (savedChannel ? { type: 'jid', value: savedChannel.jid } : null);

      if (!effectiveRef) {
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'SALURAN BELUM DIATUR',
            'Atur saluran dulu dengan `!setch https://whatsapp.com/channel/...` atau sertakan link saluran setelah `!postch`.',
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      if (target.kind === 'video') {
        const declaredSeconds = Number(target.info?.seconds || 0);
        if (declaredSeconds > MAX_AUDIO_STICKER_DURATION_SECONDS + 1) {
          await sender.sendText(
            sock,
            replyJid,
            formatNotice(
              'PERHATIAN',
              `Durasi video (${declaredSeconds} detik) melebihi batas maksimal ${MAX_AUDIO_STICKER_DURATION_SECONDS} detik untuk stiker audio.`,
            ),
            { quoted: msg },
          );
          return 'warn';
        }
      }

      const wm = parseWatermarkArgs(watermarkText);
      let workDir = null;
      try {
        const channel = await resolveNewsletterTarget(sock, effectiveRef);
        workDir = await createTempWorkDir();
        const mediaBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const inputPath = path.join(workDir, `ch_in.${target.ext}`);
        await fs.promises.writeFile(inputPath, mediaBuffer);

        let sentKind = 'Stiker Statis';
        let postedMsgId = '';

        if (target.kind === 'video') {
          const info = await probeMediaInfo(inputPath);
          const videoMaxSeconds = info.hasAudio
            ? MAX_AUDIO_STICKER_DURATION_SECONDS
            : MAX_STICKER_DURATION_SECONDS;
          if (info.duration > videoMaxSeconds + 1.2) {
            await sender.sendText(
              sock,
              replyJid,
              formatNotice(
                'PERHATIAN',
                `Durasi video (${Math.ceil(info.duration)} detik) melebihi batas maksimal ${videoMaxSeconds} detik.`,
              ),
              { quoted: msg },
            );
            return 'warn';
          }

          if (info.hasAudio) {
            const syncedMaxSeconds =
              info.videoDuration > 0
                ? Math.min(info.videoDuration, MAX_AUDIO_STICKER_DURATION_SECONDS)
                : MAX_AUDIO_STICKER_DURATION_SECONDS;
            const [rawWebp, { opusBuffer, actualSeconds }] = await Promise.all([
              convertVideoToAnimatedWebpBuffer(inputPath, workDir, {
                maxSeconds: syncedMaxSeconds,
              }),
              convertToOpusBuffer(inputPath, workDir, syncedMaxSeconds),
            ]);
            const webpBuffer = injectStickerExif(rawWebp, wm);
            postedMsgId = await sender.sendSoundStickerToNewsletter(sock, channel.jid, {
              webpBuffer,
              opusBuffer,
              durationSeconds: actualSeconds,
              fetchFn: newsletterFetch,
            });
            sentKind = `Stiker Audio (${actualSeconds} dtk)`;
          } else {
            const rawWebp = await convertVideoToAnimatedWebpBuffer(inputPath, workDir);
            const webpBuffer = injectStickerExif(rawWebp, wm);
            postedMsgId = await sender.sendStickerToNewsletter(sock, channel.jid, webpBuffer, {
              isAnimated: true,
              fetchFn: newsletterFetch,
            });
            sentKind = 'Stiker Animasi';
          }
        } else if (target.kind === 'sticker') {
          const taggedWebp = watermarkText ? injectStickerExif(mediaBuffer, wm) : mediaBuffer;
          const animated = Boolean(target.info?.isAnimated) || isAnimatedWebp(taggedWebp);
          postedMsgId = await sender.sendStickerToNewsletter(sock, channel.jid, taggedWebp, {
            isAnimated: animated,
            fetchFn: newsletterFetch,
          });
          sentKind = animated ? 'Stiker Animasi' : 'Stiker Statis';
        } else {
          const rawWebp = await convertImageToStaticWebpBuffer(inputPath, workDir);
          const taggedWebp = injectStickerExif(rawWebp, wm);
          postedMsgId = await sender.sendStickerToNewsletter(sock, channel.jid, taggedWebp, {
            isAnimated: false,
            fetchFn: newsletterFetch,
          });
          sentKind = 'Stiker Statis';
        }

        await sender.sendText(
          sock,
          replyJid,
          [
            '*BERHASIL DIKIRIM KE SALURAN*',
            '',
            `Saluran : ${channel.name}`,
            `Tipe    : ${sentKind}`,
            `ID      : ${postedMsgId}`,
          ].join('\n'),
          { quoted: msg },
        );
        sysLog.info(`!postch ${sentKind} terkirim -> ${channel.jid} (id=${postedMsgId})`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!postch gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MENGIRIM KE SALURAN',
            err?.message ||
              `Pastikan nomor bot adalah Admin Saluran dan media valid (maks ${MAX_AUDIO_STICKER_DURATION_SECONDS} detik untuk stiker audio).`,
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
];
