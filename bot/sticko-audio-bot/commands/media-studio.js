import fs from 'node:fs';
import path from 'node:path';
import {
  downloadMediaMessage,
  extractMessageContent,
} from '@whiskeysockets/baileys';
import {
  cleanupDir,
  convertImageToStaticWebpBuffer,
  convertMediaToMp3,
  convertMediaToVoiceNote,
  convertToOpusBuffer,
  convertVideoToAnimatedWebpBuffer,
  convertWebpToMp4,
  convertWebpToPng,
  createBratStickerWebpBuffer,
  createStickerMemeWebpBuffer,
  createTempWorkDir,
  MAX_AUDIO_STICKER_DURATION_SECONDS,
  MAX_STICKER_DURATION_SECONDS,
  probeMediaInfo,
} from '../lib/media.js';
import {
  DEFAULT_AUTHOR_NAME,
  DEFAULT_PACK_NAME,
  DEFAULT_PUBLISHER_NAME,
  injectStickerExif,
  isAnimatedWebp,
  STICKER_WEB_URL,
} from '../lib/webp-exif.js';
import { sysLog } from '../lib/logger.js';

const MAX_INCOMING_MEDIA_BYTES = 25 * 1024 * 1024; // 25 MB safety limit for Termux

function formatUsageGuide(title, intro, examples) {
  return [
    `*FORMAT PERINTAH — ${title}*`,
    '',
    intro,
    ...examples.map((ex) => `- ${ex}`),
    '',
    `> Ketik \`!menu\` untuk melihat seluruh perintah.`,
  ].join('\n');
}

function formatNotice(heading, detail) {
  return `*${heading}*\n${detail}`;
}

function classifyMediaContent(content) {
  if (!content || typeof content !== 'object') return null;
  if (content.imageMessage) {
    return { kind: 'image', info: content.imageMessage, ext: 'jpg' };
  }
  if (content.videoMessage) {
    return { kind: 'video', info: content.videoMessage, ext: 'mp4' };
  }
  if (content.ptvMessage) {
    return { kind: 'video', info: content.ptvMessage, ext: 'mp4' };
  }
  if (content.stickerMessage) {
    return { kind: 'sticker', info: content.stickerMessage, ext: 'webp' };
  }
  if (content.audioMessage) {
    return { kind: 'audio', info: content.audioMessage, ext: 'ogg' };
  }
  if (content.documentMessage) {
    const mime = String(content.documentMessage.mimetype || '').toLowerCase();
    const fileName = String(content.documentMessage.fileName || '').toLowerCase();
    const extMatch = fileName.match(/\.([a-z0-9]{2,5})$/);
    const fileExt = extMatch ? extMatch[1] : '';

    if (mime.startsWith('image/') || ['jpg', 'jpeg', 'png', 'webp', 'bmp'].includes(fileExt)) {
      return {
        kind: 'image',
        info: content.documentMessage,
        ext: fileExt || (mime.includes('webp') ? 'webp' : 'png'),
      };
    }
    if (mime.startsWith('video/') || ['mp4', 'mov', 'mkv', 'webm', 'gif'].includes(fileExt)) {
      return { kind: 'video', info: content.documentMessage, ext: fileExt || 'mp4' };
    }
    if (mime.startsWith('audio/') || ['mp3', 'm4a', 'ogg', 'opus', 'wav', 'aac'].includes(fileExt)) {
      return {
        kind: 'audio',
        info: content.documentMessage,
        ext: fileExt || (mime.includes('mpeg') ? 'mp3' : 'ogg'),
      };
    }
  }
  return null;
}

export function resolveTargetMedia(msg, allowedKinds, botUserId = '') {
  const allowed = new Set(allowedKinds);
  const directContent = extractMessageContent(msg?.message);
  const direct = classifyMediaContent(directContent);
  if (direct && allowed.has(direct.kind)) {
    return {
      ...direct,
      targetMsg: { key: msg.key, message: directContent },
      isQuoted: false,
    };
  }

  const contextInfo =
    directContent?.extendedTextMessage?.contextInfo ||
    directContent?.imageMessage?.contextInfo ||
    directContent?.videoMessage?.contextInfo ||
    directContent?.documentMessage?.contextInfo ||
    null;

  const quotedContent = contextInfo?.quotedMessage
    ? extractMessageContent(contextInfo.quotedMessage)
    : null;
  const quoted = classifyMediaContent(quotedContent);
  if (quoted && allowed.has(quoted.kind)) {
    const botBase = String(botUserId || '').split(':')[0].split('@')[0];
    const partBase = String(contextInfo?.participant || '').split(':')[0].split('@')[0];
    return {
      ...quoted,
      targetMsg: {
        key: {
          remoteJid: msg.key.remoteJid,
          fromMe: Boolean(botBase && partBase && botBase === partBase),
          id: contextInfo?.stanzaId || msg.key.id,
          participant: contextInfo?.participant,
        },
        message: quotedContent,
      },
      isQuoted: true,
    };
  }

  return null;
}

function formatAuthorWithWebLink(rawAuthor) {
  const base = String(rawAuthor ?? '').trim() || DEFAULT_PUBLISHER_NAME;
  if (base.includes(STICKER_WEB_URL)) {
    return base.slice(0, 128);
  }
  const suffix = `\n${STICKER_WEB_URL}`;
  const maxBaseLen = Math.max(128 - suffix.length, 0);
  return `${base.slice(0, maxBaseLen)}${suffix}`;
}

export function parseWatermarkArgs(rawArgs, { requireInput = false } = {}) {
  const trimmed = String(rawArgs || '').trim();
  if (!trimmed) {
    if (requireInput) return null;
    return { packName: DEFAULT_PACK_NAME, authorName: DEFAULT_AUTHOR_NAME };
  }
  if (trimmed.includes('|')) {
    const [rawPack, ...rest] = trimmed.split('|');
    const packName = rawPack.trim() || DEFAULT_PACK_NAME;
    const rawAuthor = rest.join('|').trim();
    const authorName = rawAuthor ? formatAuthorWithWebLink(rawAuthor) : DEFAULT_AUTHOR_NAME;
    return { packName, authorName };
  }
  return { packName: trimmed, authorName: DEFAULT_AUTHOR_NAME };
}

export function parseMemeArgs(rawArgs) {
  const trimmed = String(rawArgs || '').trim();
  if (!trimmed) return null;
  if (trimmed.includes('|')) {
    const [top, ...rest] = trimmed.split('|');
    const topText = top.trim();
    const bottomText = rest.join('|').trim();
    if (!topText && !bottomText) return null;
    return { topText, bottomText };
  }
  return { topText: '', bottomText: trimmed };
}

function extractQuotedText(msg) {
  const directContent = extractMessageContent(msg?.message);
  const contextInfo =
    directContent?.extendedTextMessage?.contextInfo ||
    directContent?.imageMessage?.contextInfo ||
    directContent?.videoMessage?.contextInfo ||
    null;
  const quoted = contextInfo?.quotedMessage
    ? extractMessageContent(contextInfo.quotedMessage)
    : null;
  if (!quoted) return '';
  return String(
    quoted.conversation ||
      quoted.extendedTextMessage?.text ||
      quoted.imageMessage?.caption ||
      quoted.videoMessage?.caption ||
      '',
  ).trim();
}

export function parseBratArgs(rawArgs, quotedText = '') {
  let rest = String(rawArgs || '').trim();
  let bgColor = 'white';
  let textColor = 'black';

  const flagMatch = rest.match(/^-(hitam|black|dark|hijau|green)(?:[\s\n]+([\s\S]*))?$/i);
  if (flagMatch) {
    const mode = flagMatch[1].toLowerCase();
    rest = (flagMatch[2] || '').trim();
    if (mode === 'hitam' || mode === 'black' || mode === 'dark') {
      bgColor = 'black';
      textColor = 'white';
    } else if (mode === 'hijau' || mode === 'green') {
      bgColor = '#8ACE00';
      textColor = 'black';
    }
  }

  const finalText = rest || String(quotedText || '').trim();
  if (!finalText) return null;
  return { text: finalText, bgColor, textColor };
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

const CATEGORY = 'Stiker & Media Studio';

export const mediaStudioCommands = [
  {
    name: 'sa',
    aliases: ['stikeraudio', 'audio'],
    category: CATEGORY,
    usage: '`!sa [Paket|Author]`',
    description: `Video ≤${MAX_AUDIO_STICKER_DURATION_SECONDS} dtk ke stiker audio`,
    mediaJob: true,
    doneEmoji: '🔊',
    async execute({ sock, msg, replyJid, argsText, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['video'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'STIKER AUDIO',
            `Kirim atau balas video bersuara (maksimal ${MAX_AUDIO_STICKER_DURATION_SECONDS} detik) dengan perintah:`,
            ['`!sa`', '`!sa NamaPaket|Author`'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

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

      const wm = parseWatermarkArgs(argsText);
      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const videoBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const inputPath = path.join(workDir, 'sa_input.mp4');
        await fs.promises.writeFile(inputPath, videoBuffer);

        const info = await probeMediaInfo(inputPath);
        if (info.duration > MAX_AUDIO_STICKER_DURATION_SECONDS + 1.2) {
          await sender.sendText(
            sock,
            replyJid,
            formatNotice(
              'PERHATIAN',
              `Durasi video (${Math.ceil(info.duration)} detik) melebihi batas maksimal ${MAX_AUDIO_STICKER_DURATION_SECONDS} detik.`,
            ),
            { quoted: msg },
          );
          return 'warn';
        }
        if (info.hasVideo && !info.hasAudio) {
          await sender.sendText(
            sock,
            replyJid,
            formatNotice(
              'PERHATIAN',
              'Video tidak memiliki suara. Gunakan `!s` untuk membuat stiker animasi tanpa suara.',
            ),
            { quoted: msg },
          );
          return 'warn';
        }

        // Sync video & audio to the exact same timeline (never clamp to floored `videoMessage.seconds`,
        // and never let an oversized audio track bleed past the video loop end).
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

        await sender.sendSoundSticker(sock, replyJid, {
          webpBuffer,
          opusBuffer,
          durationSeconds: actualSeconds,
          quoted: msg,
        });
        sysLog.info(`!sa stiker audio terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!sa gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            `Video tidak dapat diubah menjadi stiker audio. Pastikan durasi maksimal ${MAX_AUDIO_STICKER_DURATION_SECONDS} detik dan memiliki suara.`,
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 's',
    aliases: ['stiker', 'sticker'],
    category: CATEGORY,
    usage: '`!s [Paket|Author]`',
    description: `Foto/GIF/video ≤${MAX_STICKER_DURATION_SECONDS} dtk ke stiker`,
    mediaJob: true,
    doneEmoji: '✨',
    async execute({ sock, msg, replyJid, argsText, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['image', 'video'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'STIKER',
            `Kirim atau balas foto, GIF, atau video (maksimal ${MAX_STICKER_DURATION_SECONDS} detik) dengan perintah:`,
            ['`!s`', '`!s NamaPaket|Author`'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      if (target.kind === 'video') {
        const declaredSeconds = Number(target.info?.seconds || 0);
        if (declaredSeconds > MAX_STICKER_DURATION_SECONDS + 1) {
          await sender.sendText(
            sock,
            replyJid,
            formatNotice(
              'PERHATIAN',
              `Durasi video (${declaredSeconds} detik) terlalu panjang. Maksimal ${MAX_STICKER_DURATION_SECONDS} detik untuk stiker animasi.`,
            ),
            { quoted: msg },
          );
          return 'warn';
        }
      }

      const wm = parseWatermarkArgs(argsText);
      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const mediaBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const inputPath = path.join(workDir, `sticker_in.${target.ext}`);
        await fs.promises.writeFile(inputPath, mediaBuffer);

        let rawWebp;
        if (target.kind === 'video') {
          const info = await probeMediaInfo(inputPath);
          if (info.duration > MAX_STICKER_DURATION_SECONDS + 1.2) {
            await sender.sendText(
              sock,
              replyJid,
              formatNotice(
                'PERHATIAN',
                `Durasi video (${Math.ceil(info.duration)} detik) melebihi batas maksimal ${MAX_STICKER_DURATION_SECONDS} detik.`,
              ),
              { quoted: msg },
            );
            return 'warn';
          }
          rawWebp = await convertVideoToAnimatedWebpBuffer(inputPath, workDir);
        } else {
          rawWebp = await convertImageToStaticWebpBuffer(inputPath, workDir);
        }

        const taggedWebp = injectStickerExif(rawWebp, wm);
        await sender.sendSticker(sock, replyJid, taggedWebp, {
          isAnimated: target.kind === 'video',
          quoted: msg,
        });
        sysLog.info(`!s stiker ${target.kind === 'video' ? 'animasi' : 'statis'} terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!s gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Media tidak dapat diubah menjadi stiker. Pastikan format valid dan ukuran maksimal 25 MB.',
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 'wm',
    aliases: ['take', 'steal'],
    category: CATEGORY,
    usage: '`!wm Paket|Author`',
    description: 'Ubah watermark paket & author',
    mediaJob: true,
    doneEmoji: '✨',
    async execute({ sock, msg, replyJid, argsText, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['sticker'], sock.user?.id);
      const wm = parseWatermarkArgs(argsText, { requireInput: true });
      if (!target || !wm) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'WATERMARK STIKER',
            'Balas (reply) sebuah stiker lalu ketik perintah:',
            ['`!wm NamaPaket|NamaAuthor`', 'Contoh: `!wm Koleksi Utama|Sticko`'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      try {
        const stickerBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const updatedWebp = injectStickerExif(stickerBuffer, wm);
        const animated = Boolean(target.info?.isAnimated) || isAnimatedWebp(updatedWebp);

        await sender.sendSticker(sock, replyJid, updatedWebp, {
          isAnimated: animated,
          quoted: msg,
        });
        sysLog.info(`!wm watermark diubah (${wm.packName} | ${wm.authorName}) -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!wm gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Watermark stiker tidak dapat diubah. Pastikan pesan yang dibalas adalah stiker WebP yang valid.',
          ),
          { quoted: msg },
        );
        return 'error';
      }
    },
  },
  {
    name: 'toimg',
    aliases: ['toimage'],
    category: CATEGORY,
    usage: '`!toimg`',
    description: 'Stiker ke gambar PNG',
    mediaJob: true,
    doneEmoji: '🖼️',
    async execute({ sock, msg, replyJid, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['sticker'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'STIKER KE GAMBAR',
            'Balas (reply) sebuah stiker lalu ketik:',
            ['`!toimg` — konversi ke gambar PNG', '`!tovid` — konversi stiker animasi ke video MP4'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const stickerBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const { pngBuffer, width, height, jpegThumbnail } = await convertWebpToPng(
          stickerBuffer,
          workDir,
        );
        await sender.sendImage(sock, replyJid, {
          buffer: pngBuffer,
          mimetype: 'image/png',
          width,
          height,
          jpegThumbnail,
          caption: 'Konversi selesai (PNG).',
          quoted: msg,
        });
        sysLog.info(`!toimg stiker -> PNG terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!toimg gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Stiker tidak dapat diubah menjadi gambar. Untuk stiker gerak, gunakan `!tovid`.',
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 'tovid',
    aliases: ['tovideo', 'tomp4', 'togif'],
    category: CATEGORY,
    usage: '`!tovid` / `!togif`',
    description: 'Stiker ke video MP4/GIF',
    mediaJob: true,
    doneEmoji: '🎬',
    async execute({ sock, msg, replyJid, commandName, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['sticker'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'STIKER KE VIDEO',
            'Balas (reply) sebuah stiker lalu ketik:',
            ['`!tovid` — kirim sebagai video MP4', '`!togif` — kirim sebagai GIF berulang'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      const asGif = commandName === 'togif';
      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const stickerBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const { mp4Buffer, seconds, width, height, jpegThumbnail } = await convertWebpToMp4(
          stickerBuffer,
          workDir,
        );
        await sender.sendVideo(sock, replyJid, {
          buffer: mp4Buffer,
          mimetype: 'video/mp4',
          seconds,
          width,
          height,
          jpegThumbnail,
          gifPlayback: asGif,
          caption: asGif ? 'Konversi selesai (GIF).' : 'Konversi selesai (MP4).',
          quoted: msg,
        });
        sysLog.info(`!${commandName} stiker -> MP4 terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!${commandName} gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Stiker tidak dapat diubah menjadi video. Pastikan stiker valid dan layanan FFmpeg aktif.',
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 'tomp3',
    aliases: ['toaudio'],
    category: CATEGORY,
    usage: '`!tomp3`',
    description: 'Video/VN ke audio MP3',
    mediaJob: true,
    doneEmoji: '🎵',
    async execute({ sock, msg, replyJid, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['video', 'audio'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'EKSTRAK AUDIO MP3',
            'Kirim atau balas video / voice note lalu ketik:',
            ['`!tomp3`'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const mediaBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const inputPath = path.join(workDir, `mp3_in.${target.ext}`);
        await fs.promises.writeFile(inputPath, mediaBuffer);

        const info = await probeMediaInfo(inputPath);
        if (info.hasVideo && !info.hasAudio) {
          await sender.sendText(
            sock,
            replyJid,
            formatNotice('PERHATIAN', 'Video tersebut tidak memiliki trek audio untuk diekstrak ke MP3.'),
            { quoted: msg },
          );
          return 'warn';
        }

        const { mp3Buffer, actualSeconds } = await convertMediaToMp3(inputPath, workDir, 600);
        await sender.sendAudio(sock, replyJid, {
          buffer: mp3Buffer,
          mimetype: 'audio/mpeg',
          seconds: actualSeconds,
          ptt: false,
          quoted: msg,
        });
        sysLog.info(`!tomp3 audio MP3 (${actualSeconds}s) terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!tomp3 gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Audio MP3 gagal diekstrak. Pastikan media memiliki suara dan ukuran maksimal 25 MB.',
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 'tovn',
    aliases: ['toptt'],
    category: CATEGORY,
    usage: '`!tovn`',
    description: 'Video/audio ke voice note',
    mediaJob: true,
    doneEmoji: '🎙️',
    async execute({ sock, msg, replyJid, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['video', 'audio'], sock.user?.id);
      if (!target) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'VOICE NOTE (PTT)',
            'Kirim atau balas video / file audio lalu ketik:',
            ['`!tovn`'],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const mediaBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        const inputPath = path.join(workDir, `vn_in.${target.ext}`);
        await fs.promises.writeFile(inputPath, mediaBuffer);

        const info = await probeMediaInfo(inputPath);
        if (info.hasVideo && !info.hasAudio) {
          await sender.sendText(
            sock,
            replyJid,
            formatNotice('PERHATIAN', 'Video tersebut tidak memiliki suara untuk dijadikan voice note.'),
            { quoted: msg },
          );
          return 'warn';
        }

        const { opusBuffer, actualSeconds, waveform } = await convertMediaToVoiceNote(
          inputPath,
          workDir,
          300,
        );
        await sender.sendAudio(sock, replyJid, {
          buffer: opusBuffer,
          mimetype: 'audio/ogg; codecs=opus',
          seconds: actualSeconds,
          ptt: true,
          waveform,
          quoted: msg,
        });
        sysLog.info(`!tovn voice note (${actualSeconds}s) terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!tovn gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Media gagal diubah menjadi voice note. Pastikan media memiliki suara dan ukuran maksimal 25 MB.',
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 'smeme',
    aliases: ['stickermeme'],
    category: CATEGORY,
    usage: '`!smeme Atas|Bawah`',
    description: 'Stiker meme teks atas & bawah',
    mediaJob: true,
    doneEmoji: '✨',
    async execute({ sock, msg, replyJid, argsText, sender, logger, downloadMedia }) {
      const target = resolveTargetMedia(msg, ['image', 'sticker'], sock.user?.id);
      const memeText = parseMemeArgs(argsText);
      if (!target || !memeText) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'STIKER MEME',
            'Kirim atau balas foto/stiker dengan format:',
            [
              '`!smeme Teks Atas|Teks Bawah`',
              '`!smeme Teks Bawah Saja`',
              'Contoh: `!smeme KETIKA CODING|LANGSUNG JALAN`',
            ],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const mediaBuffer = await downloadCheckedMedia(sock, target, logger, downloadMedia);
        let inputPath;

        if (target.kind === 'sticker') {
          const { pngBuffer } = await convertWebpToPng(mediaBuffer, workDir);
          inputPath = path.join(workDir, 'smeme_from_sticker.png');
          await fs.promises.writeFile(inputPath, pngBuffer);
        } else {
          inputPath = path.join(workDir, `smeme_in.${target.ext}`);
          await fs.promises.writeFile(inputPath, mediaBuffer);
        }

        const rawWebp = await createStickerMemeWebpBuffer(inputPath, workDir, memeText);
        const taggedWebp = injectStickerExif(rawWebp, {
          packName: DEFAULT_PACK_NAME,
          authorName: DEFAULT_AUTHOR_NAME,
        });

        await sender.sendSticker(sock, replyJid, taggedWebp, {
          isAnimated: false,
          quoted: msg,
        });
        sysLog.info(`!smeme stiker meme terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!smeme gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Stiker meme gagal dibuat. Pastikan foto valid dan FFmpeg mendukung filter teks (libfreetype).',
          ),
          { quoted: msg },
        );
        return 'error';
      } finally {
        await cleanupDir(workDir);
      }
    },
  },
  {
    name: 'brat',
    aliases: ['stikerbrat', 'sbrat'],
    category: CATEGORY,
    usage: '`!brat Teks`',
    description: 'Stiker teks gaya brat',
    mediaJob: true,
    doneEmoji: '✨',
    async execute({ sock, msg, replyJid, argsText, sender }) {
      const parsed = parseBratArgs(argsText, extractQuotedText(msg));
      if (!parsed) {
        await sender.sendText(
          sock,
          replyJid,
          formatUsageGuide(
            'STIKER BRAT',
            'Kirim teks atau balas pesan teks dengan perintah:',
            [
              '`!brat teks kamu di sini` (latar putih)',
              '`!brat -hitam teks kamu` (latar hitam)',
              '`!brat -hijau teks kamu` (latar hijau brat)',
            ],
          ),
          { quoted: msg },
        );
        return 'warn';
      }

      let workDir = null;
      try {
        workDir = await createTempWorkDir();
        const rawWebp = await createBratStickerWebpBuffer(parsed.text, workDir, {
          bgColor: parsed.bgColor,
          textColor: parsed.textColor,
        });
        const taggedWebp = injectStickerExif(rawWebp, {
          packName: DEFAULT_PACK_NAME,
          authorName: DEFAULT_AUTHOR_NAME,
        });

        await sender.sendSticker(sock, replyJid, taggedWebp, {
          isAnimated: false,
          quoted: msg,
        });
        sysLog.info(`!brat stiker brat terkirim -> ${replyJid.split('@')[0]}`);
        return 'ok';
      } catch (err) {
        sysLog.error(`!brat gagal: ${err?.message || err}`);
        await sender.sendText(
          sock,
          replyJid,
          formatNotice(
            'GAGAL MEMPROSES',
            'Stiker brat gagal dibuat. Pastikan FFmpeg mendukung filter teks (libfreetype).',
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
